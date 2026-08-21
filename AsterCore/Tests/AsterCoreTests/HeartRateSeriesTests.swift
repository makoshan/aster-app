import Foundation
import Testing
@testable import AsterCore

@Suite("Google Health heart rate series")
struct HeartRateSeriesTests {
    /// 样本时刻都贴着 `now` 的前一小时。序列按本地日历筛当天，
    /// 拉开跨度会让这条测试在某些时区的日界上翻车。
    private let now = ISO8601DateFormatter().date(
        from: "2026-07-30T12:00:00Z"
    )

    private func probe(_ json: String) -> [GoogleHealthDirectProbe] {
        [GoogleHealthDirectProbe(id: "heart-rate", data: Data(json.utf8))]
    }

    @Test("the whole day's points survive, not just the first record")
    func keepsEveryPoint() throws {
        let now = try #require(now)
        let summary = GoogleHealthDirectSummaryBuilder.build(
            probes: probe(
                #"""
                {"dataPoints":[
                  {"dataSource":{"platform":"FITBIT"},"heartRate":{"beatsPerMinute":111,"sampleTime":{"time":"2026-07-30T11:30:00Z"}}},
                  {"dataSource":{"platform":"FITBIT"},"heartRate":{"beatsPerMinute":53,"sampleTime":{"time":"2026-07-30T11:00:00Z"}}},
                  {"heartRate":{"beatsPerMinute":80,"sampleTime":{"time":"2026-07-30T11:45:00Z"}}}
                ]}
                """#
            ),
            pairedDevicesData: nil,
            now: now
        )

        #expect(summary.heartRateSeries.count == 3)
        // 升序，无论响应里怎么排。曲线的横轴指望这一点。
        #expect(
            summary.heartRateSeries.map(\.beatsPerMinute) == [53, 111, 80]
        )
        // 截图上那个「53–111 bpm」就是这个区间。
        #expect(summary.heartRateRange?.lowest == 53)
        #expect(summary.heartRateRange?.highest == 111)
    }

    @Test("a repeated timestamp counts once")
    func deduplicatesSameInstant() throws {
        let now = try #require(now)
        let summary = GoogleHealthDirectSummaryBuilder.build(
            probes: probe(
                #"""
                {"dataPoints":[
                  {"heartRate":{"beatsPerMinute":80,"sampleTime":{"time":"2026-07-30T11:45:00Z"}}},
                  {"heartRate":{"beatsPerMinute":99,"sampleTime":{"time":"2026-07-30T11:45:00Z"}}}
                ]}
                """#
            ),
            pairedDevicesData: nil,
            now: now
        )

        #expect(summary.heartRateSeries.count == 1)
    }

    @Test("points after now are dropped instead of drawn")
    func dropsFuturePoints() throws {
        let now = try #require(now)
        let summary = GoogleHealthDirectSummaryBuilder.build(
            probes: probe(
                #"""
                {"dataPoints":[
                  {"heartRate":{"beatsPerMinute":80,"sampleTime":{"time":"2026-07-30T11:45:00Z"}}},
                  {"heartRate":{"beatsPerMinute":140,"sampleTime":{"time":"2026-07-30T13:00:00Z"}}}
                ]}
                """#
            ),
            pairedDevicesData: nil,
            now: now
        )

        #expect(summary.heartRateSeries.count == 1)
        #expect(summary.heartRateRange?.highest == 80)
    }

    /// 只到天的时间字段进不了曲线：一整天的点会全叠在零点上，
    /// 那不是一条心率曲线，是一根竖线。
    @Test("a day-granularity record is skipped, not pinned to midnight")
    func skipsDayOnlyTimestamps() throws {
        let now = try #require(now)
        let summary = GoogleHealthDirectSummaryBuilder.build(
            probes: probe(
                #"""
                {"dataPoints":[
                  {"heartRate":{"beatsPerMinute":72,"date":{"year":2026,"month":7,"day":30}}}
                ]}
                """#
            ),
            pairedDevicesData: nil,
            now: now
        )

        #expect(summary.heartRateSeries.isEmpty)
        #expect(summary.heartRateRange == nil)
    }

    @Test("an empty series survives a persistence round trip")
    func decodesArchivesWithoutTheField() throws {
        let now = try #require(now)
        let summary = GoogleHealthDirectSummaryBuilder.build(
            probes: probe(
                #"""
                {"dataPoints":[
                  {"heartRate":{"beatsPerMinute":66,"sampleTime":{"time":"2026-07-30T11:10:00Z"}}}
                ]}
                """#
            ),
            pairedDevicesData: nil,
            now: now
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let restored = try decoder.decode(
            GoogleHealthSummary.self,
            from: encoder.encode(summary)
        )

        #expect(restored.heartRateSeries == summary.heartRateSeries)
    }
}
