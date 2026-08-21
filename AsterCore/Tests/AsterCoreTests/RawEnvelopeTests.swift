import Foundation
import Testing

@testable import AsterCore

/// T3 的验收：信封不是只写存储。
///
/// 每种信封都要有一条"存 → 读 → 重新解析 → 与直通路径产出的记录相等"的
/// 往返测试。没有重放器的保险库，"可重算"只是信仰。
@Suite("原始信封")
struct RawEnvelopeTests {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return c
    }()

    private func makeStore() throws -> RawEnvelopeStore {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("aster-raw-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        return RawEnvelopeStore(containerURL: root)
    }

    private func day(_ d: Int, hour: Int = 8) -> Date {
        calendar.date(
            from: DateComponents(year: 2026, month: 8, day: d, hour: hour)
        )!
    }

    // MARK: - 命名与保留策略（纯函数）

    @Test("信封 ID 是 raw/{来源}/{日期}/{概念}，来源先 slug 化")
    func identifierShape() {
        let id = RawEnvelope.identifier(
            source: "Google Health / Fitbit",
            day: Date(timeIntervalSince1970: 1_786_000_000),
            concept: "steps.json"
        )
        // "/" 直接拼进路径会造出一层假目录
        #expect(id == "raw/google-health-fitbit/2026-08-06/steps.json")
        #expect(RawEnvelope.slug("···") == "unknown")
    }

    @Test("保留策略：先删过期，总量仍超标再按最旧删")
    func retentionDropsOldestFirst() {
        let now = day(20)
        let files = [
            // 200 天前：过期
            RawEnvelope.StoredFile(identifier: "raw/a/old/x", byteCount: 10, day: now.addingTimeInterval(-200 * 86_400)),
            RawEnvelope.StoredFile(identifier: "raw/a/d1/x", byteCount: 60, day: now.addingTimeInterval(-3 * 86_400)),
            RawEnvelope.StoredFile(identifier: "raw/a/d2/x", byteCount: 60, day: now.addingTimeInterval(-2 * 86_400)),
            RawEnvelope.StoredFile(identifier: "raw/a/d3/x", byteCount: 60, day: now.addingTimeInterval(-1 * 86_400)),
        ]
        let doomed = RawEnvelope.expired(
            among: files, now: now, retentionDays: 180, maxTotalBytes: 150
        )
        #expect(doomed.map(\.identifier) == ["raw/a/old/x", "raw/a/d1/x"])

        // 都在期内、总量也够放时一个都不删
        #expect(
            RawEnvelope.expired(
                among: files, now: now, retentionDays: 365, maxTotalBytes: 1_000
            ).isEmpty
        )
    }

    // MARK: - 落盘往返

    @Test("存进去的字节读回来一模一样，压缩的自动解开")
    func storeRoundTripsBytes() throws {
        let store = try makeStore()
        let payload = Data("{\"steps\":8000}".utf8)
        let id = try store.save(
            payload, source: "Google Health / Fitbit", day: day(15),
            concept: "steps.json"
        )
        #expect(try store.load(id) == payload)

        let compressedID = try store.save(
            payload, source: "aster-band", day: day(15),
            concept: "rr-intervals.json", compressed: true
        )
        #expect(compressedID.hasSuffix(".zlib"))
        #expect(try store.load(compressedID) == payload)
    }

    @Test("清理与容量披露走的是路径里的日期，不是文件系统时间")
    func pruneUsesPathDay() throws {
        let store = try makeStore()
        try store.save(Data("old".utf8), source: "s", day: day(15).addingTimeInterval(-200 * 86_400), concept: "a.json")
        try store.save(Data("new".utf8), source: "s", day: day(15), concept: "b.json")
        #expect(store.storedFiles().count == 2)
        #expect(store.totalByteCount() == 6)

        let removed = store.prune(now: day(15))
        #expect(removed.count == 1)
        #expect(store.storedFiles().count == 1)

        try store.deleteAll()
        #expect(store.storedFiles().isEmpty)
    }

    // MARK: - 重放器（信封的存在理由）

    @Test("Google 信封重放：读回原文重新解析，与直通路径产出同一条记录")
    func googleEnvelopeReplaysToSameRecord() throws {
        let store = try makeStore()
        let now = day(15)
        let hrvResponse = Data(
            #"{"dataPoints":[{"dataSource":{"platform":"FITBIT"},"dailyHeartRateVariability":{"date":{"year":2026,"month":8,"day":15},"averageHeartRateVariabilityMilliseconds":52}}]}"#.utf8
        )
        let probes = [GoogleHealthDirectProbe(id: "daily-heart-rate-variability", data: hrvResponse)]

        // 直通：这次同步存了信封，并按信封 ID 建记录
        let identifier = try store.save(
            hrvResponse,
            source: GoogleHealthSummary.directSourceName,
            day: now,
            concept: "daily-heart-rate-variability.json"
        )
        var live = AsterState.production
        live.apply(
            googleHealth: GoogleHealthDirectSummaryBuilder.build(
                probes: probes, pairedDevicesData: nil, now: now,
                rawEnvelopeIDs: ["daily-heart-rate-variability": identifier]
            )
        )

        // 重放：只从磁盘上的原文出发，不碰上面那份 probes
        let replayed = try #require(try store.load(identifier))
        var fromVault = AsterState.production
        fromVault.apply(
            googleHealth: GoogleHealthDirectSummaryBuilder.build(
                probes: [
                    GoogleHealthDirectProbe(
                        id: "daily-heart-rate-variability", data: replayed
                    ),
                ],
                pairedDevicesData: nil, now: now,
                rawEnvelopeIDs: ["daily-heart-rate-variability": identifier]
            )
        )

        let a = try #require(live.healthHistory.last)
        let b = try #require(fromVault.healthHistory.last)
        #expect(a.hrvObservations == b.hrvObservations)
        #expect(a.hrvObservations.first?.value == 52)
        // 信封 ID 在重放前后指向同一份东西
        #expect(a.hrvObservations.first?.rawEnvelopeID == identifier)
        #expect(b.hrvObservations.first?.rawEnvelopeID == identifier)
    }

    @Test("BLE 信封重放：RR 序列还原后算出同一个整夜汇总")
    func bandEnvelopeReplaysToSameSummary() throws {
        let store = try makeStore()
        let start = day(15, hour: 1)
        let intervals = Self.syntheticNight(from: start, beats: 12_000)

        let direct = try #require(
            RRIntervalAnalysis.nightlySummary(
                windows: RRIntervalAnalysis.windows(intervals: intervals),
                sessionSpan: intervals.first!.at...intervals.last!.at
            )
        )

        let payload = try JSONEncoder().encode(
            RawEnvelope.RRSeriesEnvelope(intervals: intervals)
        )
        let id = try store.save(
            payload, source: "aster-band", day: day(15),
            concept: "rr-intervals.json", compressed: true
        )

        let restored = try JSONDecoder()
            .decode(
                RawEnvelope.RRSeriesEnvelope.self,
                from: try #require(try store.load(id))
            )
            .intervals
        let replayed = try #require(
            RRIntervalAnalysis.nightlySummary(
                windows: RRIntervalAnalysis.windows(intervals: restored),
                sessionSpan: restored.first!.at...restored.last!.at
            )
        )
        // 序列编码把时间轴取整到毫秒（一夜省下 1MB 的代价），所以比的是
        // 落进记录的那些整数，外加窗口终点不超过 1 毫秒的偏差。
        #expect(replayed.rmssdMilliseconds == direct.rmssdMilliseconds)
        #expect(replayed.nightlyLowHeartRate == direct.nightlyLowHeartRate)
        #expect(replayed.windowCount == direct.windowCount)
        #expect(replayed.coverage == direct.coverage)
        #expect(abs(replayed.endedAt.timeIntervalSince(direct.endedAt)) < 0.001)
    }

    @Test("一整夜 RR 序列压缩后不超过 100KB")
    func nightlySeriesStaysSmall() throws {
        let store = try makeStore()
        // 8 小时 × 60bpm ≈ 28800 拍，比实际更密
        let intervals = Self.syntheticNight(from: day(15, hour: 1), beats: 28_800)
        let payload = try JSONEncoder().encode(
            RawEnvelope.RRSeriesEnvelope(intervals: intervals)
        )
        try store.save(
            payload, source: "aster-band", day: day(15),
            concept: "rr-intervals.json", compressed: true
        )
        let stored = try #require(store.storedFiles().first)
        #expect(
            stored.byteCount <= 100 * 1024,
            "一夜信封 \(stored.byteCount) 字节，超过 100KB 就不该按夜落盘"
        )
    }

    /// 心率在 58–62 之间轻微起伏的一夜。真实序列的抖动更大，压缩率更差，
    /// 所以这里刻意不用完全恒定的间期。
    private static func syntheticNight(
        from start: Date,
        beats: Int
    ) -> [RRIntervalAnalysis.RRInterval] {
        var at = start
        return (0..<beats).map { index in
            let seconds = 1.0 + Double((index * 37) % 120 - 60) / 1_000
            at = at.addingTimeInterval(seconds)
            return RRIntervalAnalysis.RRInterval(at: at, seconds: seconds)
        }
    }
}
