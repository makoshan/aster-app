import Foundation

public enum WorkoutCompletionFeedback: Equatable, Sendable {
    case success
    case error

    public static func forPersistence(succeeded: Bool) -> Self {
        succeeded ? .success : .error
    }
}

public struct WorkoutDurationTarget: Codable, Equatable, Sendable {
    public let minutes: Int

    public init?(minutes: Int) {
        guard (5...180).contains(minutes) else {
            return nil
        }
        self.minutes = minutes
    }

    public var duration: TimeInterval {
        TimeInterval(minutes * 60)
    }

    public func remaining(after activeDuration: TimeInterval) -> TimeInterval {
        max(0, duration - activeDuration)
    }

    public func isReached(after activeDuration: TimeInterval) -> Bool {
        activeDuration >= duration
    }
}

public enum WorkoutMotionState: Equatable, Sendable {
    case stationary
    case active
    case unknown
}

public struct WorkoutEndDetectionSnapshot: Equatable, Sendable {
    public let timestamp: Date
    public let activeDuration: TimeInterval
    public let distanceMeters: Double
    public let speedMetersPerSecond: Double?
    public let speedSampleDate: Date?
    public let motion: WorkoutMotionState
    public let heartRateBPM: Int?
    public let heartRateSampleDate: Date?

    public init(
        timestamp: Date,
        activeDuration: TimeInterval,
        distanceMeters: Double,
        speedMetersPerSecond: Double?,
        speedSampleDate: Date?,
        motion: WorkoutMotionState,
        heartRateBPM: Int?,
        heartRateSampleDate: Date?
    ) {
        self.timestamp = timestamp
        self.activeDuration = activeDuration
        self.distanceMeters = distanceMeters
        self.speedMetersPerSecond = speedMetersPerSecond
        self.speedSampleDate = speedSampleDate
        self.motion = motion
        self.heartRateBPM = heartRateBPM
        self.heartRateSampleDate = heartRateSampleDate
    }
}

public enum WorkoutEndCandidateReason: Equatable, Sendable {
    case stationary
    case heartRateCooldown
}

public struct WorkoutEndCandidate: Identifiable, Equatable, Sendable {
    public let detectedAt: Date
    public let reason: WorkoutEndCandidateReason

    public var id: Date { detectedAt }

    public init(detectedAt: Date, reason: WorkoutEndCandidateReason) {
        self.detectedAt = detectedAt
        self.reason = reason
    }
}

public struct WorkoutEndDetector: Sendable {
    private let activity: WorkoutActivityKind
    private var history: [WorkoutEndDetectionSnapshot] = []
    private var stationarySince: Date?
    private var suppressionEndsAt: Date?
    private var emittedCandidate = false

    public init(activity: WorkoutActivityKind) {
        self.activity = activity
    }

    public mutating func evaluate(
        _ snapshot: WorkoutEndDetectionSnapshot
    ) -> WorkoutEndCandidate? {
        if let suppressionEndsAt, snapshot.timestamp < suppressionEndsAt {
            history.removeAll(keepingCapacity: true)
            stationarySince = nil
            return nil
        }

        updateStationaryStart(with: snapshot)
        history.append(snapshot)
        history.removeAll {
            snapshot.timestamp.timeIntervalSince($0.timestamp) > 600
        }

        guard !emittedCandidate, snapshot.activeDuration >= 480 else {
            return nil
        }

        // A walker legitimately stands still at crossings and moves slowly, so
        // the run thresholds would end their session early. Breathing never
        // moves at all and opts out of end detection entirely.
        guard activity.tracksDistance else {
            return nil
        }
        let quietWindow: TimeInterval
        let distanceLimit: Double
        let speedLimit: Double
        switch activity {
        case .outdoorRun:
            quietWindow = 180
            distanceLimit = 30
            speedLimit = 0.5
        case .walk:
            quietWindow = 300
            distanceLimit = 25
            speedLimit = 0.4
        case .outdoorRide, .breathing:
            quietWindow = 240
            distanceLimit = 80
            speedLimit = 1.0
        }
        let cutoff = snapshot.timestamp.addingTimeInterval(-quietWindow)
        guard let reference = history.last(where: { $0.timestamp <= cutoff }) else {
            return nil
        }

        let distanceIncrease = max(0, snapshot.distanceMeters - reference.distanceMeters)
        guard distanceIncrease <= distanceLimit else {
            return nil
        }

        if
            let speed = snapshot.speedMetersPerSecond,
            let speedDate = snapshot.speedSampleDate,
            snapshot.timestamp.timeIntervalSince(speedDate) <= 20,
            speed > speedLimit
        {
            return nil
        }

        let stationarySupport = stationarySince.map {
            snapshot.timestamp.timeIntervalSince($0) >= 120
        } ?? false
        let heartRateSupport = hasFreshHeartRateCooldown(
            snapshot: snapshot,
            since: reference.timestamp
        )
        guard stationarySupport || heartRateSupport else {
            return nil
        }

        emittedCandidate = true
        return WorkoutEndCandidate(
            detectedAt: snapshot.timestamp,
            reason: stationarySupport ? .stationary : .heartRateCooldown
        )
    }

    public mutating func continueWorkout(at date: Date) {
        suppressionEndsAt = date.addingTimeInterval(600)
        resetObservation()
    }

    public mutating func resetObservation() {
        history.removeAll(keepingCapacity: true)
        stationarySince = nil
        emittedCandidate = false
    }

    private mutating func updateStationaryStart(
        with snapshot: WorkoutEndDetectionSnapshot
    ) {
        if snapshot.motion == .stationary {
            stationarySince = stationarySince ?? snapshot.timestamp
        } else {
            stationarySince = nil
        }
    }

    private func hasFreshHeartRateCooldown(
        snapshot: WorkoutEndDetectionSnapshot,
        since date: Date
    ) -> Bool {
        guard
            let currentHeartRate = snapshot.heartRateBPM,
            let sampleDate = snapshot.heartRateSampleDate,
            snapshot.timestamp.timeIntervalSince(sampleDate) <= 15
        else {
            return false
        }

        let recentMaximum = history
            .filter { observation in
                observation.timestamp >= date &&
                    observation.heartRateSampleDate.map {
                        abs(observation.timestamp.timeIntervalSince($0)) <= 15
                    } == true
            }
            .compactMap(\.heartRateBPM)
            .max()
        guard let recentMaximum else {
            return false
        }
        return recentMaximum - currentHeartRate >= 15
    }
}

public enum WorkoutPrimaryMetric: String, Codable, Equatable, Sendable {
    case pace
    case speed
    case duration
}

public enum WorkoutActivityKind: String, Codable, CaseIterable, Equatable, Sendable {
    case outdoorRun
    case outdoorRide
    case walk
    case breathing

    public var displayName: String {
        displayName(language: LocalizationStore.shared.current)
    }

    public func displayName(language: AppLanguage) -> String {
        switch self {
        case .outdoorRun:
            L("workout.activity.outdoorRun", language: language)
        case .outdoorRide:
            L("workout.activity.outdoorRide", language: language)
        case .walk:
            L("workout.activity.walk", language: language)
        case .breathing:
            L("workout.activity.breathing", language: language)
        }
    }

    public var primaryMetric: WorkoutPrimaryMetric {
        switch self {
        case .outdoorRun, .walk:
            .pace
        case .outdoorRide:
            .speed
        case .breathing:
            .duration
        }
    }

    /// Breathing is a seated session: no GPS, no route, no pace. Views must
    /// not show distance UI that will stay at zero.
    public var tracksDistance: Bool {
        self != .breathing
    }

    public var symbolName: String {
        switch self {
        case .outdoorRun: "figure.run"
        case .outdoorRide: "bicycle"
        case .walk: "figure.walk"
        case .breathing: "wind"
        }
    }
}

public enum WorkoutHeartRateSource: String, Codable, Equatable, Sendable {
    case fitbitBluetooth
    case healthKit
    case externalSensor
    case appleWatch
    case unknown

    public var displayName: String {
        displayName(language: LocalizationStore.shared.current)
    }

    public func displayName(language: AppLanguage) -> String {
        switch self {
        case .fitbitBluetooth:
            L("workout.heartRateSource.fitbitBluetooth", language: language)
        case .healthKit:
            L("workout.heartRateSource.healthKit", language: language)
        case .externalSensor:
            L("workout.heartRateSource.externalSensor", language: language)
        case .appleWatch:
            "Apple Watch"
        case .unknown:
            L("workout.heartRateSource.unknown", language: language)
        }
    }
}

public struct BluetoothHeartRateMeasurement: Equatable, Sendable {
    public let beatsPerMinute: Int
    public let energyExpendedKilojoules: Int?
    public let rrIntervalsSeconds: [Double]

    public init(
        beatsPerMinute: Int,
        energyExpendedKilojoules: Int?,
        rrIntervalsSeconds: [Double]
    ) {
        self.beatsPerMinute = beatsPerMinute
        self.energyExpendedKilojoules = energyExpendedKilojoules
        self.rrIntervalsSeconds = rrIntervalsSeconds
    }

    /// Decodes the Bluetooth SIG Heart Rate Measurement characteristic
    /// (0x2A37). Multi-byte values are little-endian and RR intervals use
    /// 1/1024-second units.
    public static func parse(_ data: Data) -> BluetoothHeartRateMeasurement? {
        let bytes = [UInt8](data)
        guard bytes.count >= 2 else {
            return nil
        }
        let flags = bytes[0]
        let usesSixteenBitHeartRate = flags & 0x01 != 0
        var index = 1

        let beatsPerMinute: Int
        if usesSixteenBitHeartRate {
            guard bytes.count >= index + 2 else {
                return nil
            }
            beatsPerMinute = Int(bytes[index]) | Int(bytes[index + 1]) << 8
            index += 2
        } else {
            beatsPerMinute = Int(bytes[index])
            index += 1
        }

        var energyExpended: Int?
        if flags & 0x08 != 0 {
            guard bytes.count >= index + 2 else {
                return nil
            }
            energyExpended = Int(bytes[index]) | Int(bytes[index + 1]) << 8
            index += 2
        }

        var rrIntervals: [Double] = []
        if flags & 0x10 != 0 {
            guard (bytes.count - index).isMultiple(of: 2) else {
                return nil
            }
            while index + 1 < bytes.count {
                let raw = Int(bytes[index]) | Int(bytes[index + 1]) << 8
                rrIntervals.append(Double(raw) / 1_024)
                index += 2
            }
        }

        guard (20...300).contains(beatsPerMinute) else {
            return nil
        }
        return BluetoothHeartRateMeasurement(
            beatsPerMinute: beatsPerMinute,
            energyExpendedKilojoules: energyExpended,
            rrIntervalsSeconds: rrIntervals
        )
    }
}

public struct WorkoutRoutePoint: Codable, Equatable, Sendable {
    public let timestamp: Date
    public let latitude: Double
    public let longitude: Double
    public let altitudeMeters: Double
    public let horizontalAccuracyMeters: Double

    public init(
        timestamp: Date,
        latitude: Double,
        longitude: Double,
        altitudeMeters: Double,
        horizontalAccuracyMeters: Double
    ) {
        self.timestamp = timestamp
        self.latitude = latitude
        self.longitude = longitude
        self.altitudeMeters = altitudeMeters
        self.horizontalAccuracyMeters = horizontalAccuracyMeters
    }
}

public struct WorkoutHeartRateSample: Codable, Equatable, Sendable {
    public let timestamp: Date
    public let beatsPerMinute: Double
    public let source: WorkoutHeartRateSource

    public init(
        timestamp: Date,
        beatsPerMinute: Double,
        source: WorkoutHeartRateSource
    ) {
        self.timestamp = timestamp
        self.beatsPerMinute = beatsPerMinute
        self.source = source
    }
}

public struct WorkoutMinimizedAISummary: Codable, Equatable, Sendable {
    public let activity: WorkoutActivityKind
    public let activeDurationSeconds: TimeInterval
    public let distanceMeters: Double
    public let averagePaceSecondsPerKilometer: Double?
    public let averageSpeedKilometersPerHour: Double?
    public let averageHeartRateBPM: Int?
    public let maximumHeartRateBPM: Int?
    public let routePointCount: Int
    public let heartRateSampleCount: Int
}

public struct RecordedWorkout: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let activity: WorkoutActivityKind
    public let startedAt: Date
    public let endedAt: Date
    public let activeDuration: TimeInterval
    public let elapsedDuration: TimeInterval
    public let distanceMeters: Double
    public let route: [WorkoutRoutePoint]
    public let heartRateSamples: [WorkoutHeartRateSample]
    public let averageHeartRateBPM: Int?
    public let maximumHeartRateBPM: Int?

    public init(
        id: UUID = UUID(),
        activity: WorkoutActivityKind = .outdoorRun,
        startedAt: Date,
        endedAt: Date,
        activeDuration: TimeInterval,
        elapsedDuration: TimeInterval,
        distanceMeters: Double,
        route: [WorkoutRoutePoint],
        heartRateSamples: [WorkoutHeartRateSample],
        averageHeartRateBPM: Int?,
        maximumHeartRateBPM: Int?
    ) {
        self.id = id
        self.activity = activity
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.activeDuration = activeDuration
        self.elapsedDuration = elapsedDuration
        self.distanceMeters = distanceMeters
        self.route = route
        self.heartRateSamples = heartRateSamples
        self.averageHeartRateBPM = averageHeartRateBPM
        self.maximumHeartRateBPM = maximumHeartRateBPM
    }

    public var averagePaceSecondsPerKilometer: Double? {
        guard distanceMeters >= 10, activeDuration > 0 else {
            return nil
        }
        return activeDuration / (distanceMeters / 1_000)
    }

    public var averageSpeedKilometersPerHour: Double? {
        guard distanceMeters >= 10, activeDuration > 0 else {
            return nil
        }
        return (distanceMeters / 1_000) / (activeDuration / 3_600)
    }

    /// Raw coordinates and sample timestamps deliberately stay out of the
    /// payload that can be offered to a user-selected LLM provider.
    public var minimizedAISummary: WorkoutMinimizedAISummary {
        WorkoutMinimizedAISummary(
            activity: activity,
            activeDurationSeconds: activeDuration,
            distanceMeters: distanceMeters,
            averagePaceSecondsPerKilometer: activity.primaryMetric == .pace
                ? averagePaceSecondsPerKilometer
                : nil,
            averageSpeedKilometersPerHour: activity.primaryMetric == .speed
                ? averageSpeedKilometersPerHour
                : nil,
            averageHeartRateBPM: averageHeartRateBPM,
            maximumHeartRateBPM: maximumHeartRateBPM,
            routePointCount: route.count,
            heartRateSampleCount: heartRateSamples.count
        )
    }
}

public enum WorkoutSessionError: Error, Equatable, Sendable {
    case endBeforeStart
}

public struct WorkoutSessionAccumulator: Equatable, Sendable {
    public let activity: WorkoutActivityKind
    public let startedAt: Date
    public private(set) var routePoints: [WorkoutRoutePoint] = []
    public private(set) var heartRateSamples: [WorkoutHeartRateSample] = []
    public private(set) var distanceMeters: Double = 0
    public private(set) var isPaused = false

    private var pausedDuration: TimeInterval = 0
    private var pausedAt: Date?

    public init(
        activity: WorkoutActivityKind = .outdoorRun,
        startedAt: Date
    ) {
        self.activity = activity
        self.startedAt = startedAt
    }

    public mutating func pause(at date: Date) {
        guard !isPaused, date >= startedAt else {
            return
        }
        isPaused = true
        pausedAt = date
    }

    public mutating func resume(at date: Date) {
        guard isPaused, let pausedAt, date >= pausedAt else {
            return
        }
        pausedDuration += date.timeIntervalSince(pausedAt)
        self.pausedAt = nil
        isPaused = false
    }

    public func activeDuration(at date: Date) -> TimeInterval {
        let elapsed = max(0, date.timeIntervalSince(startedAt))
        let currentPause = pausedAt.map { max(0, date.timeIntervalSince($0)) } ?? 0
        return max(0, elapsed - pausedDuration - currentPause)
    }

    @discardableResult
    public mutating func addRoutePoint(_ point: WorkoutRoutePoint) -> Bool {
        guard !isPaused,
              point.timestamp >= startedAt,
              point.horizontalAccuracyMeters >= 0,
              point.horizontalAccuracyMeters <= 50,
              (-90...90).contains(point.latitude),
              (-180...180).contains(point.longitude),
              routePoints.last.map({ point.timestamp > $0.timestamp }) ?? true
        else {
            return false
        }

        if let previous = routePoints.last {
            distanceMeters += Self.distance(from: previous, to: point)
        }
        routePoints.append(point)
        return true
    }

    @discardableResult
    public mutating func addHeartRateSample(
        _ sample: WorkoutHeartRateSample
    ) -> Bool {
        guard !isPaused,
              sample.timestamp >= startedAt,
              (20...300).contains(sample.beatsPerMinute),
              heartRateSamples.last.map({ sample.timestamp > $0.timestamp }) ?? true
        else {
            return false
        }
        heartRateSamples.append(sample)
        return true
    }

    public func finish(at date: Date) throws -> RecordedWorkout {
        guard date >= startedAt else {
            throw WorkoutSessionError.endBeforeStart
        }
        let roundedHeartRates = heartRateSamples.map(\.beatsPerMinute)
        let averageHeartRate = roundedHeartRates.isEmpty
            ? nil
            : Int((roundedHeartRates.reduce(0, +) / Double(roundedHeartRates.count)).rounded())
        let maximumHeartRate = roundedHeartRates.max().map { Int($0.rounded()) }

        return RecordedWorkout(
            activity: activity,
            startedAt: startedAt,
            endedAt: date,
            activeDuration: activeDuration(at: date),
            elapsedDuration: date.timeIntervalSince(startedAt),
            distanceMeters: distanceMeters,
            route: routePoints,
            heartRateSamples: heartRateSamples,
            averageHeartRateBPM: averageHeartRate,
            maximumHeartRateBPM: maximumHeartRate
        )
    }

    private static func distance(
        from first: WorkoutRoutePoint,
        to second: WorkoutRoutePoint
    ) -> Double {
        let earthRadiusMeters = 6_371_000.0
        let latitudeDelta = radians(second.latitude - first.latitude)
        let longitudeDelta = radians(second.longitude - first.longitude)
        let firstLatitude = radians(first.latitude)
        let secondLatitude = radians(second.latitude)
        let a = sin(latitudeDelta / 2) * sin(latitudeDelta / 2)
            + cos(firstLatitude) * cos(secondLatitude)
            * sin(longitudeDelta / 2) * sin(longitudeDelta / 2)
        let angle = 2 * atan2(sqrt(a), sqrt(1 - a))
        return earthRadiusMeters * angle
    }

    private static func radians(_ degrees: Double) -> Double {
        degrees * .pi / 180
    }
}

/// 从 BLE 心率带广播的逐拍 R-R 间期算出 HRV 读数。
///
/// 与 `NightlyHRV` 的分工：那个负责「从一堆已有 HRV 读数里挑今天的代表值」，
/// 这个负责「把原始间期变成读数」——它是那个的上游。窗口结果可以直接
/// 转成 `HRVSample` 喂给 `NightlyHRV.reading(from:day:)`。
///
/// 门槛全部来自 HealthyPi Move 固件的实现（见
/// docs/research/2026-08-14-healthypi-move-firmware-provenance.md），
/// 那是别人替我们踩过的坑；只有一条有意相反，见 `validIntervals`。
///
/// 只用于**夜间静止**场景。光学/胸带测到的是 PRV，静止时才适合当 HRV 近似，
/// 而我们没有 IMU 数据可以验证白天的静止假设。
public enum RRIntervalAnalysis {
    /// 生理上可信的间期范围（对应 40–200 bpm）。
    public static let minIntervalMilliseconds = 300.0
    public static let maxIntervalMilliseconds = 1_500.0
    /// 相邻间期的最大跳变比例。超过它的多半是漏拍或伪影，不是心率变化。
    public static let maxJumpRatio = 0.2
    public static let windowSeconds: TimeInterval = 5 * 60
    /// 一个窗口至少要有这么多有效间期，统计量才有意义。
    public static let minimumIntervalsPerWindow = 30
    /// 有效间期的时间总和至少要占窗口的这个比例。
    public static let minimumWindowCoverage = 0.5
    /// 整夜有效窗口至少要覆盖会话时长的这个比例，否则这一夜不落盘。
    public static let minimumNightCoverage = 0.5

    public struct RRInterval: Equatable, Sendable {
        /// 这一拍结束的时刻。BLE 通知不带逐拍时间戳，由采集侧按到达时间
        /// 倒推铺出时间轴。
        public let at: Date
        public let seconds: Double

        public init(at: Date, seconds: Double) {
            self.at = at
            self.seconds = seconds
        }

        public var milliseconds: Double { seconds * 1_000 }
    }

    public struct WindowSample: Equatable, Sendable {
        public let start: Date
        public let rmssdMilliseconds: Double
        public let meanHeartRate: Double
        public let intervalCount: Int

        public init(
            start: Date,
            rmssdMilliseconds: Double,
            meanHeartRate: Double,
            intervalCount: Int
        ) {
            self.start = start
            self.rmssdMilliseconds = rmssdMilliseconds
            self.meanHeartRate = meanHeartRate
            self.intervalCount = intervalCount
        }
    }

    public struct NightSummary: Equatable, Sendable {
        public let rmssdMilliseconds: Int
        /// 恒为 `.rmssd`。口径跟着数值走，不留给调用方填。
        public let method: HRVMeasurementMethod
        public let nightlyLowHeartRate: Int
        public let windowCount: Int
        public let coverage: Double
        /// 这一夜的结束时刻（会话跨度终点）。整夜中位数没有自己的时刻，
        /// 窗口终点是唯一诚实的答案，也是写进 `HRVObservation.observedAt`
        /// 的那个值。
        public let endedAt: Date

        public init(
            rmssdMilliseconds: Int,
            method: HRVMeasurementMethod = .rmssd,
            nightlyLowHeartRate: Int,
            windowCount: Int,
            coverage: Double,
            endedAt: Date
        ) {
            self.rmssdMilliseconds = rmssdMilliseconds
            self.method = method
            self.nightlyLowHeartRate = nightlyLowHeartRate
            self.windowCount = windowCount
            self.coverage = coverage
            self.endedAt = endedAt
        }
    }

    /// 逐拍质检。
    ///
    /// 与 HealthyPi 固件有意不同的一点：**等值连拍全部保留**。他们把完全相同的
    /// 连续 R-R 当成重复包丢掉，代价写在他们自己的风险清单里——RMSSD 会偏高。
    /// 心率极稳时本来就该出现相同的间期，丢掉它们等于只留下了有变化的那些。
    public static func validIntervals(_ intervals: [RRInterval]) -> [RRInterval] {
        var kept: [RRInterval] = []
        for interval in intervals {
            let ms = interval.milliseconds
            guard ms >= minIntervalMilliseconds, ms <= maxIntervalMilliseconds else {
                continue
            }
            // 与上一个**保留下来的**间期比较：连着两个伪影时，第二个不该
            // 拿第一个伪影当参照被放行。
            if let previous = kept.last {
                let jump = abs(ms - previous.milliseconds) / previous.milliseconds
                guard jump <= maxJumpRatio else { continue }
            }
            kept.append(interval)
        }
        return kept
    }

    /// 切成 5 分钟窗口并逐窗算 RMSSD。达不到样本数或覆盖率的窗口直接消失，
    /// 不返回一个凑出来的数。
    public static func windows(intervals: [RRInterval]) -> [WindowSample] {
        let valid = validIntervals(intervals)
        guard let first = valid.first else { return [] }

        var samples: [WindowSample] = []
        var windowStart = first.at
        var bucket: [RRInterval] = []

        func flush() {
            defer { bucket.removeAll(keepingCapacity: true) }
            guard bucket.count >= minimumIntervalsPerWindow else { return }
            let covered = bucket.reduce(0.0) { $0 + $1.seconds }
            guard covered / windowSeconds >= minimumWindowCoverage else { return }
            guard let rmssd = rootMeanSquareOfSuccessiveDifferences(bucket) else {
                return
            }
            let meanSeconds = covered / Double(bucket.count)
            samples.append(
                WindowSample(
                    start: windowStart,
                    rmssdMilliseconds: rmssd,
                    meanHeartRate: 60 / meanSeconds,
                    intervalCount: bucket.count
                )
            )
        }

        for interval in valid {
            while interval.at.timeIntervalSince(windowStart) >= windowSeconds {
                flush()
                windowStart = windowStart.addingTimeInterval(windowSeconds)
            }
            bucket.append(interval)
        }
        flush()
        return samples
    }

    /// 夜间 RMSSD 的算法身份。臂带那条 HRV 是 Aster 自己从逐拍 RR 算的，
    /// AHDS 里它的 provenance.method 是 `aster_derived`——而 aster_derived
    /// 没有算法版本就不合规。
    public enum NightlyHRVAlgorithm {
        public static let id = "aster-nightly-rmssd"
        public static let version = 1
    }

    /// 整夜汇总。取窗口 RMSSD 的**中位数**而不是均值——一段失眠或一次翻身
    /// 造成的极端窗口不该拖垮整夜的结论。
    public static func nightlySummary(
        windows: [WindowSample],
        sessionSpan: ClosedRange<Date>
    ) -> NightSummary? {
        guard !windows.isEmpty else { return nil }
        let sessionSeconds = sessionSpan.upperBound
            .timeIntervalSince(sessionSpan.lowerBound)
        guard sessionSeconds > 0 else { return nil }

        let coverage = Double(windows.count) * windowSeconds / sessionSeconds
        guard coverage >= minimumNightCoverage else { return nil }

        guard
            let rmssd = RobustBaseline.median(windows.map(\.rmssdMilliseconds)),
            let lowest = windows.map(\.meanHeartRate).min()
        else {
            return nil
        }
        return NightSummary(
            rmssdMilliseconds: Int(rmssd.rounded()),
            nightlyLowHeartRate: Int(lowest.rounded()),
            windowCount: windows.count,
            coverage: min(coverage, 1),
            endedAt: sessionSpan.upperBound
        )
    }

    /// `RMSSD = sqrt(Σ(RRᵢ − RRᵢ₋₁)² / (N−1))`，样本口径。
    ///
    /// 相邻差是在**过滤后**的序列上算的，所以会跨过被丢弃的伪影。这是通行
    /// 做法，但也意味着伪影密集的时段 RMSSD 会偏高——覆盖率门槛正是挡这个的。
    private static func rootMeanSquareOfSuccessiveDifferences(
        _ intervals: [RRInterval]
    ) -> Double? {
        guard intervals.count >= 2 else { return nil }
        let squaredSum = zip(intervals.dropFirst(), intervals).reduce(0.0) {
            let delta = $1.0.milliseconds - $1.1.milliseconds
            return $0 + delta * delta
        }
        return (squaredSum / Double(intervals.count - 1)).squareRoot()
    }

    /// 一次夜间记录会话。
    ///
    /// BLE 通知不带逐拍时间戳，只带"截至此刻的最近几拍"。时间轴由到达时刻
    /// 往回倒推：最后一拍结束于收到通知的那一刻，往前依次减去各自时长。
    /// 这也是唯一能把多拍一包的通知铺成连续时间轴的办法。
    public struct Session: Equatable, Sendable {
        public private(set) var intervals: [RRInterval] = []
        public let startedAt: Date
        /// 最近一次收到有效心跳的时刻。断连后用它判断这次会话是否该收尾。
        public private(set) var lastBeatAt: Date

        public init(startedAt: Date) {
            self.startedAt = startedAt
            lastBeatAt = startedAt
        }

        public mutating func append(
            _ measurement: BluetoothHeartRateMeasurement,
            receivedAt: Date
        ) {
            guard !measurement.rrIntervalsSeconds.isEmpty else { return }
            let total = measurement.rrIntervalsSeconds.reduce(0, +)
            var at = receivedAt.addingTimeInterval(-total)
            for seconds in measurement.rrIntervalsSeconds {
                at = at.addingTimeInterval(seconds)
                intervals.append(RRInterval(at: at, seconds: seconds))
            }
            lastBeatAt = max(lastBeatAt, receivedAt)
        }

        /// 收尾并汇总。会话跨度按首末心跳算，而不是按"开始记录到现在"——
        /// 用户可能开了记录却过一小时才戴上，那段空白不该算进覆盖率的分母。
        public func summarize() -> NightSummary? {
            guard let first = intervals.first, let last = intervals.last else {
                return nil
            }
            guard last.at > first.at else { return nil }
            return RRIntervalAnalysis.nightlySummary(
                windows: RRIntervalAnalysis.windows(intervals: intervals),
                sessionSpan: first.at...last.at
            )
        }
    }

    /// 窗口结果转成 `HRVSample`，交给 `NightlyHRV.reading(from:day:)` 按它
    /// 既有的夜间窗口与中位数规则选出当天代表值——不在这里另立一套。
    public static func hrvSamples(from windows: [WindowSample]) -> [HRVSample] {
        windows.map {
            HRVSample(milliseconds: $0.rmssdMilliseconds, observedAt: $0.start)
        }
    }
}
