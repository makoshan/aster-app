import Foundation

/// 可重放的原始信封。
///
/// 远程响应解析完即丢是这套数据模型最大的缺口：算法一变，历史就永远无法
/// 重算，"派生值带算法版本"于是只剩一半——知道它是哪版算的，却拿不回
/// 当时的输入。信封把输入留下来，重放器才有东西可放。
///
/// **范围刻意收窄到远程来源**（Google Health probe 响应、BLE 夜间 RR 序列）。
/// HealthKit 豁免：它本身就是一个带 provenance 的持久加密库，再抄一份既没有
/// 新信息，又多一份要保护的副本。
public enum RawEnvelope {
    /// 单份信封最长留 180 天。
    public static let retentionDays = 180
    /// 全部信封的总量上限。超了按最旧先删——原始副本是为了重算，
    /// 不是为了永久归档。
    public static let maxTotalBytes = 200 * 1024 * 1024

    /// 路径里的来源段。`Google Health / Fitbit` 直接拼进路径会造出一层
    /// 假目录，还会让 ID 依赖展示名的措辞——展示名改一次，历史信封就全成孤儿。
    public static func slug(_ source: String) -> String {
        let mapped = source.lowercased().map { character -> Character in
            character.isLetter || character.isNumber ? character : "-"
        }
        let collapsed = String(mapped)
            .split(separator: "-", omittingEmptySubsequences: true)
            .joined(separator: "-")
        return collapsed.isEmpty ? "unknown" : collapsed
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    /// `raw/{source}/{yyyy-MM-dd}/{concept}`。这个相对路径就是信封的稳定 ID：
    /// 同一天同一来源同一概念重同步会覆盖同一份，`HRVObservation.rawEnvelopeID`
    /// 因此在重放前后指向同一个东西。
    public static func identifier(
        source: String,
        day: Date,
        concept: String
    ) -> String {
        "raw/\(slug(source))/\(dayFormatter.string(from: day))/\(concept)"
    }

    /// 目录里的一份信封。保留策略是纯函数，只吃这个。
    public struct StoredFile: Equatable, Sendable {
        public let identifier: String
        public let byteCount: Int
        public let day: Date

        public init(identifier: String, byteCount: Int, day: Date) {
            self.identifier = identifier
            self.byteCount = byteCount
            self.day = day
        }
    }

    /// 该删哪些：先删过期的，再在总量仍超标时按最旧继续删。
    /// 返回待删清单而不是直接动手——纯函数才测得动，也才好在删之前给用户看。
    public static func expired(
        among files: [StoredFile],
        now: Date,
        retentionDays: Int = retentionDays,
        maxTotalBytes: Int = maxTotalBytes
    ) -> [StoredFile] {
        let cutoff = now.addingTimeInterval(-Double(retentionDays) * 86_400)
        var doomed = files.filter { $0.day < cutoff }
        var survivors = files.filter { $0.day >= cutoff }
            .sorted { $0.day < $1.day }

        var total = survivors.reduce(0) { $0 + $1.byteCount }
        while total > maxTotalBytes, !survivors.isEmpty {
            let oldest = survivors.removeFirst()
            total -= oldest.byteCount
            doomed.append(oldest)
        }
        return doomed
    }

    /// BLE 夜间 RR 序列的紧凑编码：起点 + 每拍的「相对毫秒 / 间期毫秒」两个整数。
    ///
    /// 直接把 `[RRInterval]` 编成 JSON 对象数组，一夜三万拍要 1MB 出头；
    /// 换成整数对再 zlib，落到几十 KB。原始副本占的是用户的手机空间，
    /// 省下来的每一 MB 都是真的。
    public struct RRSeriesEnvelope: Codable, Equatable, Sendable {
        public let startedAt: Date
        /// 相对 `startedAt` 的毫秒偏移。
        public let offsetsMs: [Int]
        /// 每拍的 R-R 间期毫秒。与 `offsetsMs` 一一对应。
        public let intervalsMs: [Int]

        public init(intervals: [RRIntervalAnalysis.RRInterval]) {
            let start = intervals.first?.at ?? Date(timeIntervalSince1970: 0)
            startedAt = start
            offsetsMs = intervals.map {
                Int(($0.at.timeIntervalSince(start) * 1_000).rounded())
            }
            intervalsMs = intervals.map { Int($0.milliseconds.rounded()) }
        }

        /// 重放：还原成 `RRInterval` 序列，喂回 `RRIntervalAnalysis` 那条直通路径。
        public var intervals: [RRIntervalAnalysis.RRInterval] {
            zip(offsetsMs, intervalsMs).map { offset, milliseconds in
                RRIntervalAnalysis.RRInterval(
                    at: startedAt.addingTimeInterval(Double(offset) / 1_000),
                    seconds: Double(milliseconds) / 1_000
                )
            }
        }
    }
}

/// 信封的落盘/读回/清理。
///
/// 两条纪律和 `AsterStateFileStore` 一致，理由也一样：
/// `completeFileProtection` 让锁屏后的文件读不出来，排除 iCloud 备份
/// 让原始副本不会跟着备份漂到别处去——它是为了在**这台设备上**重算而存的。
public struct RawEnvelopeStore: Sendable {
    /// 信封目录的上级。ID 自带 `raw/` 前缀，所以拼路径时从这里起算。
    public let containerURL: URL

    public var rootURL: URL { containerURL.appendingPathComponent("raw") }

    public init(containerURL: URL) {
        self.containerURL = containerURL
    }

    private func url(for identifier: String) -> URL {
        identifier.split(separator: "/").reduce(containerURL) {
            $0.appendingPathComponent(String($1))
        }
    }

    /// 存一份，返回稳定 ID。`compressed` 为真时落盘的是 zlib，读回时自动解开。
    @discardableResult
    public func save(
        _ payload: Data,
        source: String,
        day: Date,
        concept: String,
        compressed: Bool = false
    ) throws -> String {
        let identifier = RawEnvelope.identifier(
            source: source,
            day: day,
            concept: compressed ? "\(concept).zlib" : concept
        )
        let fileURL = url(for: identifier)
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let bytes = compressed ? try Self.deflate(payload) : payload
        #if os(iOS)
        try bytes.write(to: fileURL, options: [.atomic, .completeFileProtection])
        #else
        try bytes.write(to: fileURL, options: [.atomic])
        #endif
        try excludeFromBackup(rootURL)
        return identifier
    }

    public func load(_ identifier: String) throws -> Data? {
        guard let bytes = try? Data(contentsOf: url(for: identifier)) else {
            return nil
        }
        return identifier.hasSuffix(".zlib") ? try Self.inflate(bytes) : bytes
    }

    /// 目录里现存的全部信封，供保留策略与容量披露使用。
    public func storedFiles() -> [RawEnvelope.StoredFile] {
        let manager = FileManager.default
        guard
            let walker = manager.enumerator(
                at: rootURL,
                includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]
            )
        else { return [] }

        // 按路径分量数截，不按字符串前缀截：临时目录这类地方
        // `/var/…` 与 `/private/var/…` 是同一处，字符串一减就减出个
        // `/private` 前缀，ID 于是指向不存在的路径——清理会安静地什么都没删。
        let base = containerURL.resolvingSymlinksInPath().pathComponents
        var files: [RawEnvelope.StoredFile] = []
        for case let fileURL as URL in walker {
            let values = try? fileURL.resourceValues(
                forKeys: [.fileSizeKey, .isRegularFileKey]
            )
            guard values?.isRegularFile == true, let size = values?.fileSize else {
                continue
            }
            let components = Array(
                fileURL.resolvingSymlinksInPath().pathComponents.dropFirst(base.count)
            )
            // 日期取自路径中间那一段，不取文件系统时间——从备份恢复出来的
            // 文件时间是恢复那天，按它算保留期会把旧信封当新的留着。
            guard
                components.count >= 3,
                let day = RawEnvelope.day(from: components[2])
            else { continue }
            files.append(
                RawEnvelope.StoredFile(
                    identifier: components.joined(separator: "/"),
                    byteCount: size,
                    day: day
                )
            )
        }
        return files
    }

    public func totalByteCount() -> Int {
        storedFiles().reduce(0) { $0 + $1.byteCount }
    }

    /// 按保留策略清理，返回删掉的 ID。
    @discardableResult
    public func prune(now: Date = Date()) -> [String] {
        let doomed = RawEnvelope.expired(among: storedFiles(), now: now)
        for file in doomed {
            try? FileManager.default.removeItem(at: url(for: file.identifier))
        }
        return doomed.map(\.identifier)
    }

    /// 「删除全部数据」必须连它一起删——原始副本是数据，不是缓存。
    public func deleteAll() throws {
        guard FileManager.default.fileExists(atPath: rootURL.path()) else { return }
        try FileManager.default.removeItem(at: rootURL)
    }

    private func excludeFromBackup(_ url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path()) else { return }
        var target = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try target.setResourceValues(values)
    }

    private static func deflate(_ data: Data) throws -> Data {
        try (data as NSData).compressed(using: .zlib) as Data
    }

    private static func inflate(_ data: Data) throws -> Data {
        try (data as NSData).decompressed(using: .zlib) as Data
    }
}

extension RawEnvelope {
    static func day(from text: String) -> Date? {
        dayFormatter.date(from: text)
    }
}
