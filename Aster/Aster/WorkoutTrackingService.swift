@preconcurrency import CoreLocation
@preconcurrency import CoreMotion
@preconcurrency import HealthKit
import Foundation
import UserNotifications

@MainActor
private final class WorkoutReminderScheduler {
    private static let requestIdentifier = "Aster.workout.target-duration"
    private let center = UNUserNotificationCenter.current()
    private var generation = UUID()

    func schedule(after interval: TimeInterval, activity: WorkoutActivityKind) {
        guard interval > 0 else {
            cancel()
            return
        }

        let token = UUID()
        generation = token
        center.removePendingNotificationRequests(
            withIdentifiers: [Self.requestIdentifier]
        )

        Task { @MainActor [weak self] in
            guard let self else { return }
            let granted = (try? await center.requestAuthorization(
                options: [.alert, .sound]
            )) == true
            guard granted, generation == token else { return }

            let content = UNMutableNotificationContent()
            content.title = L("svc.workout.targetReachedTitle")
            content.body = L("svc.workout.targetReachedBody", activity.displayName)
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(
                timeInterval: max(1, interval),
                repeats: false
            )
            let request = UNNotificationRequest(
                identifier: Self.requestIdentifier,
                content: content,
                trigger: trigger
            )
            try? await center.add(request)
        }
    }

    func cancel() {
        generation = UUID()
        center.removePendingNotificationRequests(
            withIdentifiers: [Self.requestIdentifier]
        )
    }
}

@MainActor
final class WorkoutTrackingService: NSObject, ObservableObject {
    enum Phase: Equatable {
        case ready
        case active
        case paused
        case finished
    }

    @Published private(set) var phase: Phase = .ready
    @Published private(set) var now = Date()
    @Published private(set) var distanceMeters: Double = 0
    @Published private(set) var route: [WorkoutRoutePoint] = []
    @Published private(set) var currentHeartRateBPM: Int?
    @Published private(set) var currentHeartRateSource: WorkoutHeartRateSource?
    @Published private(set) var heartRateSampleDate: Date?
    @Published private(set) var locationStatus = L("svc.workout.locationNotStarted")
    @Published private(set) var heartRateStatus = L("svc.workout.heartRateWaitingStart")
    @Published private(set) var completedWorkout: RecordedWorkout?
    @Published private(set) var targetReached = false
    @Published private(set) var suspectedEnd: WorkoutEndCandidate?

    let activity: WorkoutActivityKind
    let durationTarget: WorkoutDurationTarget?

    private let locationManager: CLLocationManager?
    private let motionManager: CMMotionActivityManager?
    private let healthStore = HKHealthStore()
    private let reminderScheduler = WorkoutReminderScheduler()
    private var accumulator: WorkoutSessionAccumulator?
    private var clockTask: Task<Void, Never>?
    private var healthQuery: HKQuery?
    private let isPreviewMode: Bool
    private var endDetector: WorkoutEndDetector
    private var motionState: WorkoutMotionState = .unknown
    private var currentSpeedMetersPerSecond: Double?
    private var speedSampleDate: Date?
    /// start() 在等待用户回应首次定位授权弹窗；回应后才真正开始计时。
    private var isAwaitingInitialLocationDecision = false

    lazy private(set) var bluetoothHeartRateService: BluetoothHeartRateService = {
        let service = BluetoothHeartRateService()
        service.onStatusChange = { [weak self] status in
            self?.heartRateStatus = status
        }
        service.onMeasurement = { [weak self] measurement, date, _ in
            self?.ingestBluetoothHeartRate(measurement, at: date)
        }
        return service
    }()

    override convenience init() {
        self.init(activity: .outdoorRun, durationTarget: nil)
    }

    init(
        activity: WorkoutActivityKind,
        durationTarget: WorkoutDurationTarget? = nil
    ) {
        self.activity = activity
        self.durationTarget = durationTarget
        endDetector = WorkoutEndDetector(activity: activity)
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        isPreviewMode = arguments.contains("--workout-preview") ||
            arguments.contains("--workout-summary-preview")
        #else
        isPreviewMode = false
        #endif
        locationManager = isPreviewMode ? nil : CLLocationManager()
        motionManager = isPreviewMode ? nil : CMMotionActivityManager()
        super.init()
        locationManager?.delegate = self
        locationManager?.activityType = .fitness
        locationManager?.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        locationManager?.distanceFilter = 3
        locationManager?.pausesLocationUpdatesAutomatically = false

        // `loadPreviewSession` 本身在 `#if DEBUG` 里，调用点也要同样保护：
        // Release 下 `isPreviewMode` 恒为 false，但编译期仍要找得到这个符号。
        #if DEBUG
        if isPreviewMode {
            loadPreviewSession()
        }
        #endif
    }

    deinit {
        clockTask?.cancel()
    }

    var activeDuration: TimeInterval {
        accumulator?.activeDuration(at: now) ?? completedWorkout?.activeDuration ?? 0
    }

    var averagePaceSecondsPerKilometer: Double? {
        guard distanceMeters >= 10, activeDuration > 0 else {
            return nil
        }
        return activeDuration / (distanceMeters / 1_000)
    }

    var averageSpeedKilometersPerHour: Double? {
        guard distanceMeters >= 10, activeDuration > 0 else {
            return nil
        }
        return (distanceMeters / 1_000) / (activeDuration / 3_600)
    }

    var targetRemaining: TimeInterval? {
        durationTarget?.remaining(after: activeDuration)
    }

    var heartRateFreshnessText: String {
        guard let heartRateSampleDate else {
            return heartRateStatus
        }
        let seconds = max(0, Int(now.timeIntervalSince(heartRateSampleDate).rounded()))
        if seconds <= 5 {
            return L("svc.workout.updatedJustNow")
        }
        if seconds <= 60 {
            return L("svc.workout.updatedSecondsAgo", "\(seconds)")
        }
        return L("svc.workout.sampleDelayed")
    }

    func start() {
        guard phase == .ready else {
            return
        }
        if isPreviewMode {
            return
        }

        // 第一次运动时先把授权问完，再开始计时。否则弹窗盖在屏幕上
        // 的几十秒里秒表已经在走，用户第一条记录就带着一段"授权用时"。
        if let locationManager,
           CLLocationManager.locationServicesEnabled(),
           locationManager.authorizationStatus == .notDetermined {
            isAwaitingInitialLocationDecision = true
            locationStatus = L("svc.workout.waitingLocationAuth")
            locationManager.requestWhenInUseAuthorization()
            return
        }

        requestMotionAuthorizationThenBegin()
    }

    /// 体能训练权限如果留到 `beginSession()` 里才碰，系统会把它排在定位
    /// 弹窗后面，结果用户运动结束回到列表页才看到它。这里在计时开始前
    /// 一次问完，无论用户是否同意都继续。
    private func requestMotionAuthorizationThenBegin() {
        guard
            let motionManager,
            CMMotionActivityManager.isActivityAvailable(),
            CMMotionActivityManager.authorizationStatus() == .notDetermined
        else {
            beginSession()
            return
        }

        let now = Date()
        motionManager.queryActivityStarting(
            from: now.addingTimeInterval(-60),
            to: now,
            to: .main
        ) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.beginSession()
            }
        }
    }

    private func beginSession() {
        guard phase == .ready else {
            return
        }

        let startDate = Date()
        accumulator = WorkoutSessionAccumulator(
            activity: activity,
            startedAt: startDate
        )
        phase = .active
        now = startDate
        startClock()
        startLocationIfAuthorized()
        startMotionObservation()
        scheduleTargetReminderIfNeeded()
        bluetoothHeartRateService.startScanning()
        Task { [weak self] in
            await self?.startHeartRateObservation(from: startDate)
        }
    }

    func pause() {
        guard phase == .active else {
            return
        }
        let date = Date()
        accumulator?.pause(at: date)
        now = date
        phase = .paused
        locationManager?.stopUpdatingLocation()
        stopMotionObservation()
        reminderScheduler.cancel()
        suspectedEnd = nil
        endDetector.resetObservation()
    }

    func resume() {
        guard phase == .paused else {
            return
        }
        let date = Date()
        accumulator?.resume(at: date)
        now = date
        phase = .active
        startLocationIfAuthorized()
        startMotionObservation()
        scheduleTargetReminderIfNeeded()
        endDetector.resetObservation()
    }

    func finish() -> RecordedWorkout? {
        guard phase == .active || phase == .paused else {
            return completedWorkout
        }
        let date = Date()
        now = date
        locationManager?.stopUpdatingLocation()
        stopMotionObservation()
        reminderScheduler.cancel()
        stopHealthObservation()
        if !isPreviewMode {
            bluetoothHeartRateService.stop()
        }
        clockTask?.cancel()
        clockTask = nil

        completedWorkout = try? accumulator?.finish(at: date)
        phase = .finished
        return completedWorkout
    }

    func discard() {
        locationManager?.stopUpdatingLocation()
        stopMotionObservation()
        reminderScheduler.cancel()
        stopHealthObservation()
        if !isPreviewMode {
            bluetoothHeartRateService.stop()
        }
        clockTask?.cancel()
        clockTask = nil
        accumulator = nil
        route = []
        distanceMeters = 0
        currentHeartRateBPM = nil
        currentHeartRateSource = nil
        heartRateSampleDate = nil
        completedWorkout = nil
        targetReached = false
        suspectedEnd = nil
        endDetector.resetObservation()
        phase = .ready
    }

    func continueAfterSuspectedEnd() {
        endDetector.continueWorkout(at: Date())
        suspectedEnd = nil
    }

    private func startClock() {
        clockTask?.cancel()
        clockTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                let date = Date()
                self?.now = date
                self?.evaluateWorkoutState(at: date)
            }
        }
    }

    private func scheduleTargetReminderIfNeeded() {
        guard
            !targetReached,
            let durationTarget
        else {
            reminderScheduler.cancel()
            return
        }
        reminderScheduler.schedule(
            after: durationTarget.remaining(after: activeDuration),
            activity: activity
        )
    }

    private func evaluateWorkoutState(at date: Date) {
        guard phase == .active else { return }

        if
            !targetReached,
            durationTarget?.isReached(after: activeDuration) == true
        {
            targetReached = true
            reminderScheduler.cancel()
        }

        guard suspectedEnd == nil else { return }
        suspectedEnd = endDetector.evaluate(.init(
            timestamp: date,
            activeDuration: activeDuration,
            distanceMeters: distanceMeters,
            speedMetersPerSecond: currentSpeedMetersPerSecond,
            speedSampleDate: speedSampleDate,
            motion: motionState,
            heartRateBPM: currentHeartRateBPM,
            heartRateSampleDate: heartRateSampleDate
        ))
    }

    private func startMotionObservation() {
        guard
            let motionManager,
            CMMotionActivityManager.isActivityAvailable()
        else {
            motionState = .unknown
            return
        }
        motionManager.startActivityUpdates(to: .main) { [weak self] activity in
            Task { @MainActor [weak self] in
                guard let self, phase == .active else { return }
                if activity?.stationary == true {
                    motionState = .stationary
                } else if
                    activity?.walking == true ||
                    activity?.running == true ||
                    activity?.cycling == true ||
                    activity?.automotive == true
                {
                    motionState = .active
                } else {
                    motionState = .unknown
                }
            }
        }
    }

    private func stopMotionObservation() {
        motionManager?.stopActivityUpdates()
        motionState = .unknown
    }

    private func startLocationIfAuthorized() {
        guard let locationManager else {
            return
        }
        guard CLLocationManager.locationServicesEnabled() else {
            locationStatus = L("svc.workout.locationServicesOff")
            return
        }
        switch locationManager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            locationStatus = L("svc.workout.recordingGPS")
            locationManager.startUpdatingLocation()
        case .notDetermined:
            locationStatus = L("svc.workout.waitingLocationAuth")
            locationManager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            locationStatus = L("svc.workout.locationDenied")
        @unknown default:
            locationStatus = L("svc.workout.locationUnavailable")
        }
    }

    private func startHeartRateObservation(from startDate: Date) async {
        guard HKHealthStore.isHealthDataAvailable(),
              let heartRateType = HKObjectType.quantityType(forIdentifier: .heartRate)
        else {
            heartRateStatus = L("svc.workout.appleHealthUnsupported")
            return
        }

        do {
            try await healthStore.requestAuthorization(
                toShare: [],
                read: [heartRateType]
            )
        } catch {
            heartRateStatus = L("svc.workout.heartRatePermissionDenied")
            return
        }

        heartRateStatus = L("svc.workout.waitingHeartRateDevice")
        let predicate = HKQuery.predicateForSamples(
            withStart: startDate,
            end: nil,
            options: .strictStartDate
        )
        let query = HKAnchoredObjectQuery(
            type: heartRateType,
            predicate: predicate,
            anchor: nil,
            limit: HKObjectQueryNoLimit
        ) { [weak self] _, samples, _, _, _ in
            let readings = Self.heartRateReadings(from: samples)
            Task { @MainActor [weak self] in
                self?.ingestHeartRateReadings(readings)
            }
        }
        query.updateHandler = { [weak self] _, samples, _, _, _ in
            let readings = Self.heartRateReadings(from: samples)
            Task { @MainActor [weak self] in
                self?.ingestHeartRateReadings(readings)
            }
        }
        healthQuery = query
        healthStore.execute(query)
    }

    private func stopHealthObservation() {
        if let healthQuery {
            healthStore.stop(healthQuery)
        }
        healthQuery = nil
    }

    private struct HeartRateReading: Sendable {
        let date: Date
        let beatsPerMinute: Double
        let source: WorkoutHeartRateSource
    }

    nonisolated private static func heartRateReadings(
        from samples: [HKSample]?
    ) -> [HeartRateReading] {
        let unit = HKUnit.count().unitDivided(by: .minute())
        return (samples as? [HKQuantitySample] ?? []).map { sample in
            let productType = sample.sourceRevision.productType?.lowercased() ?? ""
            let manufacturer = sample.device?.manufacturer?.lowercased() ?? ""
            let source: WorkoutHeartRateSource
            if productType.contains("watch") {
                source = .appleWatch
            } else if !manufacturer.isEmpty, !manufacturer.contains("apple") {
                source = .externalSensor
            } else {
                source = .healthKit
            }
            return HeartRateReading(
                date: sample.endDate,
                beatsPerMinute: sample.quantity.doubleValue(for: unit),
                source: source
            )
        }
    }

    private func ingestHeartRateReadings(_ readings: [HeartRateReading]) {
        guard phase == .active else {
            return
        }
        if currentHeartRateSource == .fitbitBluetooth {
            return
        }
        for reading in readings.sorted(by: { $0.date < $1.date }) {
            let sample = WorkoutHeartRateSample(
                timestamp: reading.date,
                beatsPerMinute: reading.beatsPerMinute,
                source: reading.source
            )
            guard accumulator?.addHeartRateSample(sample) == true else {
                continue
            }
            currentHeartRateBPM = Int(reading.beatsPerMinute.rounded())
            currentHeartRateSource = reading.source
            heartRateSampleDate = reading.date
            heartRateStatus = reading.source.displayName
        }
    }

    private func ingestBluetoothHeartRate(
        _ measurement: BluetoothHeartRateMeasurement,
        at date: Date
    ) {
        guard phase == .active else {
            return
        }
        let sample = WorkoutHeartRateSample(
            timestamp: date,
            beatsPerMinute: Double(measurement.beatsPerMinute),
            source: .fitbitBluetooth
        )
        guard accumulator?.addHeartRateSample(sample) == true else {
            return
        }
        stopHealthObservation()
        currentHeartRateBPM = measurement.beatsPerMinute
        currentHeartRateSource = .fitbitBluetooth
        heartRateSampleDate = date
        heartRateStatus = L("svc.workout.fitbitConnected")
    }

    #if DEBUG
    private func loadPreviewSession() {
        let startDate = Date().addingTimeInterval(-132)
        var preview = WorkoutSessionAccumulator(
            activity: activity,
            startedAt: startDate
        )
        let points: [(TimeInterval, Double, Double)] = [
            (4, 22.54310, 114.05790),
            (28, 22.54355, 114.05825),
            (56, 22.54400, 114.05880),
            (84, 22.54442, 114.05932),
            (116, 22.54486, 114.05978),
        ]
        for point in points {
            _ = preview.addRoutePoint(
                WorkoutRoutePoint(
                    timestamp: startDate.addingTimeInterval(point.0),
                    latitude: point.1,
                    longitude: point.2,
                    altitudeMeters: 8,
                    horizontalAccuracyMeters: 7
                )
            )
        }
        let heartRates: [(TimeInterval, Double)] = [
            (8, 104), (20, 112), (32, 119), (44, 126), (56, 132),
            (68, 139), (80, 144), (92, 141), (104, 147), (116, 143), (128, 137),
        ]
        for sample in heartRates {
            _ = preview.addHeartRateSample(
                WorkoutHeartRateSample(
                    timestamp: startDate.addingTimeInterval(sample.0),
                    beatsPerMinute: sample.1,
                    source: .fitbitBluetooth
                )
            )
        }
        let heartRateDate = startDate.addingTimeInterval(128)
        accumulator = preview
        distanceMeters = preview.distanceMeters
        route = preview.routePoints
        currentHeartRateBPM = 137
        currentHeartRateSource = .fitbitBluetooth
        heartRateSampleDate = heartRateDate
        locationStatus = L("svc.workout.previewRouteStatus")
        heartRateStatus = L("svc.workout.previewHeartRateStatus")
        if ProcessInfo.processInfo.arguments.contains("--workout-summary-preview") {
            completedWorkout = try? preview.finish(at: Date())
            phase = .finished
        } else {
            phase = .active
            startClock()
        }
    }
    #endif
}

extension WorkoutTrackingService: @preconcurrency CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard !isPreviewMode else {
            return
        }
        // 首次授权弹窗有了结果（无论允许与否），从这里正式开始本次运动。
        if isAwaitingInitialLocationDecision,
           manager.authorizationStatus != .notDetermined {
            isAwaitingInitialLocationDecision = false
            // 定位问完接着问体能训练，两个弹窗都在计时开始前解决。
            requestMotionAuthorizationThenBegin()
            return
        }
        guard phase == .active else {
            return
        }
        startLocationIfAuthorized()
    }

    func locationManager(
        _ manager: CLLocationManager,
        didUpdateLocations locations: [CLLocation]
    ) {
        guard phase == .active else {
            return
        }
        for location in locations.sorted(by: { $0.timestamp < $1.timestamp }) {
            let point = WorkoutRoutePoint(
                timestamp: location.timestamp,
                latitude: location.coordinate.latitude,
                longitude: location.coordinate.longitude,
                altitudeMeters: location.altitude,
                horizontalAccuracyMeters: location.horizontalAccuracy
            )
            guard accumulator?.addRoutePoint(point) == true else {
                continue
            }
            if location.speed >= 0 {
                currentSpeedMetersPerSecond = location.speed
                speedSampleDate = location.timestamp
            }
        }
        if let accumulator {
            route = accumulator.routePoints
            distanceMeters = accumulator.distanceMeters
        }
    }

    func locationManager(
        _ manager: CLLocationManager,
        didFailWithError error: any Error
    ) {
        locationStatus = L("svc.workout.gpsUnavailable")
    }
}

/// 夜间臂带记录。
///
/// 刻意不复用 `WorkoutTrackingService`：那套还带定位、运动检测和路线，
/// 睡觉时一个都不需要，开着只是白耗电。这里只要一条 BLE 心率连接。
@MainActor
final class NightlyBandRecorder {
    /// 臂带这一路的来源名。它同时是原始信封路径里那一段，所以不跟着
    /// 界面文案走——文案改一次，历史信封就全成孤儿。
    static let sourceName = "aster-band"

    private(set) var isRecording = false
    private var session: RRIntervalAnalysis.Session?
    /// nil 表示不留原始副本（测试与预览走这条）。
    private let rawEnvelopeStore: RawEnvelopeStore?

    init(rawEnvelopeStore: RawEnvelopeStore? = AppEnvironment.rawEnvelopeStore) {
        self.rawEnvelopeStore = rawEnvelopeStore
    }

    /// 状态由持有方（AppStore）镜像到自己的 @Published 上。嵌套的
    /// ObservableObject 不会把变化传给父视图，与其在这里再加一层订阅，
    /// 不如让它保持纯逻辑、只回调。
    var onBeatCountChange: ((Int) -> Void)?
    var onStatusChange: ((String) -> Void)?

    lazy private(set) var bluetoothHeartRateService: BluetoothHeartRateService = {
        let service = BluetoothHeartRateService()
        service.onStatusChange = { [weak self] status in
            self?.onStatusChange?(status)
        }
        service.onMeasurement = { [weak self] measurement, date, _ in
            guard let self, isRecording else { return }
            session?.append(measurement, receivedAt: date)
            onBeatCountChange?(session?.intervals.count ?? 0)
        }
        return service
    }()

    func start(at now: Date = Date()) {
        session = RRIntervalAnalysis.Session(startedAt: now)
        isRecording = true
        bluetoothHeartRateService.startScanning()
    }

    /// 收尾并交出汇总，外加这一夜 RR 序列信封的 ID。
    ///
    /// 达不到覆盖率门槛时返回 nil——那一夜什么都不写，由调用方告诉用户
    /// "这次没记全"，而不是落一条不可信的读数。信封同样不存：连汇总都
    /// 不可信的一夜，留着原始序列也没有可重算的东西。
    func finish() -> (summary: RRIntervalAnalysis.NightSummary, rawEnvelopeID: String?)? {
        defer {
            session = nil
            isRecording = false
            bluetoothHeartRateService.stop()
        }
        guard let session, let summary = session.summarize() else { return nil }
        return (summary, archive(intervals: session.intervals, day: summary.endedAt))
    }

    /// 整数对 + zlib：一夜三万拍的对象数组要 1MB 出头，这样落到几十 KB。
    private func archive(
        intervals: [RRIntervalAnalysis.RRInterval],
        day: Date
    ) -> String? {
        guard let rawEnvelopeStore, !intervals.isEmpty else { return nil }
        let envelope = RawEnvelope.RRSeriesEnvelope(intervals: intervals)
        guard let payload = try? JSONEncoder().encode(envelope) else { return nil }
        let identifier = try? rawEnvelopeStore.save(
            payload,
            source: NightlyBandRecorder.sourceName,
            day: day,
            concept: "rr-intervals.json",
            compressed: true
        )
        rawEnvelopeStore.prune(now: day)
        return identifier
    }
}
