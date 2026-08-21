@preconcurrency import EventKit
@preconcurrency import HealthKit
@preconcurrency import UserNotifications
import Foundation

enum SystemDataServiceError: LocalizedError, Sendable {
    case healthDataUnavailable
    case permissionDenied
    case missingDataType

    var errorDescription: String? {
        switch self {
        case .healthDataUnavailable:
            L("svc.system.healthDataUnavailable")
        case .permissionDenied:
            L("svc.system.permissionDenied")
        case .missingDataType:
            L("svc.system.missingDataType")
        }
    }
}

private final class HealthObserverCompletion: @unchecked Sendable {
    private let handler: () -> Void

    init(_ handler: @escaping () -> Void) {
        self.handler = handler
    }

    func callAsFunction() {
        handler()
    }
}

actor HealthKitService: HealthDataProviding {
    static let shared = HealthKitService()

    private let store = HKHealthStore()
    private let calendar = Calendar.autoupdatingCurrent
    private var stressObserverQueries: [HKObserverQuery] = []
    private var stressUpdateHandler: (@Sendable () async -> Void)?

    /// 静止心率基线的取样范围，与 `AcuteStressReminderPolicy` 的窗口一致。
    private static let sedentaryBaselineWindowDays = 14
    private static let sedentaryBaselineHalfWindow: TimeInterval = 2 * 60 * 60
    private static let sedentaryBaselineSampleLimit = 500

    func requestAuthorization() async throws {
        guard HKHealthStore.isHealthDataAvailable() else {
            throw SystemDataServiceError.healthDataUnavailable
        }

        // Nothing here may be Apple-Watch-exclusive. Wrist temperature, stand
        // hours, one-minute heart-rate recovery and workout effort scores were
        // removed for that reason: they can only ever be empty for a user
        // without a Watch, and an authorization sheet that asks for data the
        // app can never receive is asking for nothing. Everything below has a
        // second source — a phone, or a Fitbit through Google Health.
        let quantityIdentifiers: [HKQuantityTypeIdentifier] = [
            .stepCount,
            // 活动消耗。手机单独也写得出（步行、爬楼），不是手表专属，
            // 所以符合上面那条「不申请只有手表才有的数据」的规矩。
            .activeEnergyBurned,
            .heartRate,
            .heartRateVariabilitySDNN,
            .restingHeartRate,
            .respiratoryRate,
            // Cardio fitness carries the most weight in the body age estimate,
            // so it has to be in the very first authorization sheet — asking
            // later would leave existing users permanently without it.
            .vo2Max,
        ]
        var readTypes = Set<HKObjectType>(
            quantityIdentifiers.compactMap(HKObjectType.quantityType(forIdentifier:))
        )
        readTypes.insert(HKObjectType.workoutType())

        guard let sleepType = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else {
            throw SystemDataServiceError.missingDataType
        }
        readTypes.insert(sleepType)
        if let birthDate = HKObjectType.characteristicType(forIdentifier: .dateOfBirth) {
            readTypes.insert(birthDate)
        }

        try await store.requestAuthorization(toShare: [], read: readTypes)
    }

    func fetchAcuteStressSignal(now: Date = Date()) async throws
        -> AcuteStressSignal
    {
        let hrvStart = now.addingTimeInterval(-30 * 60)
        let heartRateStart = now.addingTimeInterval(-10 * 60)
        let workoutStart = now.addingTimeInterval(-60 * 60)

        async let hrvSample = fetchLatestQuantitySample(
            identifier: .heartRateVariabilitySDNN,
            from: hrvStart,
            to: now
        )
        async let heartRateSample = fetchLatestQuantitySample(
            identifier: .heartRate,
            from: heartRateStart,
            to: now
        )
        async let recentWorkouts = fetchWorkouts(from: workoutStart, to: now)
        async let sedentaryBaseline = fetchSedentaryHeartRateBaseline(around: now)

        let resolvedHRV = try await hrvSample
        let resolvedHeartRate = try await heartRateSample
        let resolvedWorkouts = try await recentWorkouts
        let resolvedSedentaryBaseline = (try? await sedentaryBaseline) ?? []
        let motionContext: StressMotionContext = switch resolvedHeartRate?
            .metadata?[HKMetadataKeyHeartRateMotionContext] as? Int
        {
        case HKHeartRateMotionContext.sedentary.rawValue:
            .sedentary
        case HKHeartRateMotionContext.active.rawValue:
            .active
        default:
            .unknown
        }

        return AcuteStressSignal(
            hrvMilliseconds: resolvedHRV?.quantity.doubleValue(
                for: .secondUnit(with: .milli)
            ),
            // 读的是 heartRateVariabilitySDNN，口径由此确定。
            hrvMethod: .sdnn,
            hrvObservedAt: resolvedHRV?.endDate,
            heartRateBPM: resolvedHeartRate?.quantity.doubleValue(
                for: .count().unitDivided(by: .minute())
            ),
            heartRateObservedAt: resolvedHeartRate?.endDate,
            motionContext: motionContext,
            latestWorkoutEndedAt: resolvedWorkouts.last?.endDate,
            sedentaryHeartRateBaseline: resolvedSedentaryBaseline
        )
    }

    /// 同时段静止心率基线：过去 14 天里，与当前时刻相差 ±2 小时、且系统
    /// 标记为 sedentary 的心率样本。
    ///
    /// 逐日开窗而不是拉整段再过滤，一是把返回量压到几十条，二是让昼夜
    /// 节律自动抵消——晚上八点只跟历史上的晚上八点比，凌晨评估时基线
    /// 同样取自凌晨，睡眠期因此不会混进白天的参照里。
    private func fetchSedentaryHeartRateBaseline(
        around now: Date
    ) async throws -> [HeartRateSample] {
        guard let type = HKObjectType.quantityType(forIdentifier: .heartRate) else {
            throw SystemDataServiceError.missingDataType
        }
        let startOfToday = calendar.startOfDay(for: now)
        let windows: [NSPredicate] = (1...Self.sedentaryBaselineWindowDays)
            .compactMap { offset in
                guard
                    let anchor = calendar.date(
                        byAdding: .day,
                        value: -offset,
                        to: now
                    )
                else {
                    return nil
                }
                let start = anchor.addingTimeInterval(
                    -Self.sedentaryBaselineHalfWindow
                )
                let end = min(
                    anchor.addingTimeInterval(Self.sedentaryBaselineHalfWindow),
                    startOfToday
                )
                guard end > start else { return nil }
                return HKQuery.predicateForSamples(
                    withStart: start,
                    end: end,
                    options: .strictEndDate
                )
            }
        guard !windows.isEmpty else { return [] }

        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            NSCompoundPredicate(orPredicateWithSubpredicates: windows),
            HKQuery.predicateForObjects(
                withMetadataKey: HKMetadataKeyHeartRateMotionContext,
                operatorType: .equalTo,
                value: HKHeartRateMotionContext.sedentary.rawValue
            ),
        ])
        let sort = NSSortDescriptor(
            key: HKSampleSortIdentifierEndDate,
            ascending: false
        )
        let unit = HKUnit.count().unitDivided(by: .minute())

        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: Self.sedentaryBaselineSampleLimit,
                sortDescriptors: [sort]
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                let readings = (samples as? [HKQuantitySample] ?? []).map {
                    HeartRateSample(
                        beatsPerMinute: $0.quantity.doubleValue(for: unit),
                        observedAt: $0.endDate
                    )
                }
                continuation.resume(returning: readings)
            }
            store.execute(query)
        }
    }

    func startStressMonitoring(
        onUpdate: @escaping @Sendable () async -> Void
    ) async throws {
        await stopStressMonitoring()
        stressUpdateHandler = onUpdate

        let identifiers: [HKQuantityTypeIdentifier] = [
            .heartRateVariabilitySDNN,
            .heartRate,
        ]
        let types = identifiers.compactMap {
            HKObjectType.quantityType(forIdentifier: $0)
        }
        guard types.count == identifiers.count else {
            stressUpdateHandler = nil
            throw SystemDataServiceError.missingDataType
        }

        do {
            for type in types {
                let query = HKObserverQuery(
                    sampleType: type,
                    predicate: nil
                ) { [weak self] _, completion, error in
                    guard error == nil else {
                        completion()
                        return
                    }
                    let completion = HealthObserverCompletion(completion)
                    Task {
                        await self?.handleStressUpdate()
                        completion()
                    }
                }
                stressObserverQueries.append(query)
                store.execute(query)
                try await enableImmediateBackgroundDelivery(for: type)
            }
        } catch {
            await stopStressMonitoring()
            throw error
        }
    }

    func stopStressMonitoring() async {
        let queries = stressObserverQueries
        stressObserverQueries = []
        stressUpdateHandler = nil
        queries.forEach(store.stop)

        let identifiers: [HKQuantityTypeIdentifier] = [
            .heartRateVariabilitySDNN,
            .heartRate,
        ]
        for type in identifiers.compactMap({
            HKObjectType.quantityType(forIdentifier: $0)
        }) {
            try? await disableBackgroundDelivery(for: type)
        }
    }

    private func handleStressUpdate() async {
        await stressUpdateHandler?()
    }

    private func enableImmediateBackgroundDelivery(
        for type: HKObjectType
    ) async throws {
        try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Void, Error>) in
            store.enableBackgroundDelivery(
                for: type,
                frequency: .immediate
            ) { success, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if success {
                    continuation.resume(returning: ())
                } else {
                    continuation.resume(
                        throwing: SystemDataServiceError.permissionDenied
                    )
                }
            }
        }
    }

    private func disableBackgroundDelivery(
        for type: HKObjectType
    ) async throws {
        try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Void, Error>) in
            store.disableBackgroundDelivery(for: type) { success, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if success {
                    continuation.resume(returning: ())
                } else {
                    continuation.resume(
                        throwing: SystemDataServiceError.permissionDenied
                    )
                }
            }
        }
    }

    /// Apple Health can supply the birth date, so users who granted it never
    /// have to type one. Returns nil when unauthorized or unset.
    func fetchBirthDate() -> Date? {
        guard
            let components = try? store.dateOfBirthComponents(),
            let birthDate = calendar.date(from: components)
        else {
            return nil
        }
        return birthDate
    }

    func fetchDetails() async throws -> HealthDetailsSnapshot {
        let now = Date()
        let startOfDay = calendar.startOfDay(for: now)
        let sleepStart = calendar.date(byAdding: .hour, value: -12, to: startOfDay)
            ?? startOfDay

        async let sleepSegments = fetchSleepSegments(from: sleepStart, to: now)
        async let summary = fetchTodaySummary()

        let resolvedSleep = try await sleepSegments
        let resolvedSummary = try await summary
        let age: Int? = {
            guard
                let components = try? store.dateOfBirthComponents(),
                let birthDate = calendar.date(from: components)
            else {
                return nil
            }
            return calendar.dateComponents(
                [.year],
                from: birthDate,
                to: now
            ).year
        }()

        return HealthDetailsSnapshot(
            sleep: SleepDetailSnapshot.make(
                segments: resolvedSleep,
                source: "Apple Health",
                isLive: true
            ),
            // No biological sex here on purpose: HealthKit's characteristic can
            // disagree with what the user told us. AppStore recomputes from the
            // merged history with the stored sex right after this lands, and
            // that pass is the one whose norms are right.
            biologicalAge: age.map {
                BiologicalAgeEstimator.estimate(
                    chronologicalAge: $0,
                    restingHeartRate: resolvedSummary.restingHeartRate,
                    hrvMilliseconds: resolvedSummary.hrvMilliseconds,
                    sleepMinutes: resolvedSummary.sleepMinutes,
                    steps: resolvedSummary.steps,
                    vo2Max: resolvedSummary.vo2Max
                )
            },
            origin: .live
        )
    }

    func fetchTodaySummary() async throws -> LiveHealthSummary {
        let now = Date()
        let startOfDay = calendar.startOfDay(for: now)
        let sleepStart = calendar.date(byAdding: .hour, value: -12, to: startOfDay) ?? startOfDay

        async let sleepMinutes = fetchSleepMinutes(from: sleepStart, to: now)
        // 不再取「窗口内最后一条」HRV：那条可能是下午开会时测的，同一天
        // 白天和夜间样本能差 30% 以上，比出来的是采样时点不是身体状态。
        async let hrvSamples = fetchHRVSamples(from: sleepStart, to: now)
        async let restingHeartRate = fetchLatestQuantity(
            identifier: .restingHeartRate,
            unit: .count().unitDivided(by: .minute()),
            from: sleepStart,
            to: now
        )
        async let steps = fetchCumulativeQuantity(
            identifier: .stepCount,
            unit: .count(),
            from: startOfDay,
            to: now
        )
        // `try?` 不是偷懒：活动消耗是后加的读取类型，老用户升级后在重新授权
        // 之前，HealthKit 会对它返回 authorizationNotDetermined。这里若把错误
        // 往上抛，整个 fetchTodaySummary 会跟着失败——一个新指标读不到，
        // 把睡眠、HRV、静息心率、步数全拖下水，首页只剩「读取失败」。
        // 同文件的 vo2Max 早就是这个写法，理由一样。
        async let activeEnergy: Double? = try? fetchCumulativeQuantity(
            identifier: .activeEnergyBurned,
            unit: .kilocalorie(),
            from: startOfDay,
            to: now
        )
        async let respiratoryRate: Double? = try? fetchLatestQuantity(
            identifier: .respiratoryRate,
            unit: .count().unitDivided(by: .minute()),
            from: sleepStart,
            to: now
        )
        // Cardio fitness is written every few weeks at best, so a same-day
        // window would come back nil almost always. Reach back a quarter.
        async let vo2Max: Double? = try? fetchLatestQuantity(
            identifier: .vo2Max,
            unit: HKUnit(from: "ml/(kg*min)"),
            from: calendar.date(byAdding: .day, value: -90, to: now) ?? now,
            to: now
        )

        let hrvReading = try await NightlyHRV.reading(
            from: hrvSamples,
            day: now,
            calendar: calendar
        )
        let resolvedVO2Max = await vo2Max

        return try await LiveHealthSummary(
            sleepMinutes: sleepMinutes.map { Int($0.rounded()) },
            hrvMilliseconds: hrvReading.map { Int($0.milliseconds.rounded()) },
            // HealthKit 这条路读的是 heartRateVariabilitySDNN。
            hrvMethod: .sdnn,
            // 代表值所用样本的最晚时间，不是这次读取的时间。
            hrvObservedAt: hrvReading?.observedAt,
            restingHeartRate: restingHeartRate.map { Int($0.rounded()) },
            steps: steps.map { Int($0.rounded()) },
            activeEnergyKilocalories: activeEnergy.map { Int($0.rounded()) },
            respiratoryRate: respiratoryRate,
            vo2Max: resolvedVO2Max
        )
    }

    private func fetchHRVSamples(
        from startDate: Date,
        to endDate: Date
    ) async throws -> [HRVSample] {
        guard
            let type = HKObjectType.quantityType(
                forIdentifier: .heartRateVariabilitySDNN
            )
        else {
            throw SystemDataServiceError.missingDataType
        }
        let predicate = HKQuery.predicateForSamples(
            withStart: startDate,
            end: endDate,
            options: .strictStartDate
        )
        let sort = NSSortDescriptor(
            key: HKSampleSortIdentifierEndDate,
            ascending: true
        )
        let unit = HKUnit.secondUnit(with: .milli)

        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: [sort]
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                let readings = (samples as? [HKQuantitySample] ?? []).map {
                    HRVSample(
                        milliseconds: $0.quantity.doubleValue(for: unit),
                        observedAt: $0.endDate
                    )
                }
                continuation.resume(returning: readings)
            }
            store.execute(query)
        }
    }

    /// Which apps and devices wrote the metrics we read. This inspects local
    /// sample metadata only; it never writes or uploads health values.
    func fetchDataOrigins(days: Int = 7) async -> HealthDataOriginSnapshot {
        let end = Date()
        let start = calendar.date(byAdding: .day, value: -days, to: end) ?? end
        let metricTypes: [(type: HKSampleType, metricName: String)] = [
            (HKObjectType.quantityType(forIdentifier: .stepCount), L("svc.system.metricSteps")),
            // 活动消耗同样要查来源：Fitbit 会把它写进 Apple 健康，
            // 那份和 Google 直连拉到的是同一批数据的两个副本，
            // 不标出来用户分不清屏幕上这个数到底来自哪条通道。
            (
                HKObjectType.quantityType(forIdentifier: .activeEnergyBurned),
                L("svc.system.metricActiveEnergy")
            ),
            (HKObjectType.quantityType(forIdentifier: .restingHeartRate), L("svc.system.metricRestingHeartRate")),
            (HKObjectType.quantityType(forIdentifier: .heartRateVariabilitySDNN), "HRV"),
            (HKObjectType.categoryType(forIdentifier: .sleepAnalysis), L("svc.system.metricSleep")),
        ].compactMap { type, name in
            type.map { ($0, name) }
        }

        var originSamples: [HealthDataOriginSample] = []
        for (type, metricName) in metricTypes {
            let sources = await fetchSources(of: type, from: start, to: end)
            for source in sources {
                guard let observedAt = await fetchLatestSampleDate(
                    of: type,
                    from: source,
                    startDate: start,
                    endDate: end
                ) else { continue }
                originSamples.append(
                    HealthDataOriginSample(
                        sourceName: source.name,
                        bundleIdentifier: source.bundleIdentifier,
                        metricName: metricName,
                        observedAt: observedAt
                    )
                )
            }
        }
        return HealthDataOriginSnapshot.make(samples: originSamples)
    }

    private func fetchSources(
        of type: HKSampleType,
        from startDate: Date,
        to endDate: Date
    ) async -> Set<HKSource> {
        let predicate = HKQuery.predicateForSamples(
            withStart: startDate,
            end: endDate,
            options: []
        )
        return await withCheckedContinuation { continuation in
            let query = HKSourceQuery(
                sampleType: type,
                samplePredicate: predicate
            ) { _, sources, _ in
                continuation.resume(returning: sources ?? [])
            }
            store.execute(query)
        }
    }

    private func fetchLatestSampleDate(
        of type: HKSampleType,
        from source: HKSource,
        startDate: Date,
        endDate: Date
    ) async -> Date? {
        let datePredicate = HKQuery.predicateForSamples(
            withStart: startDate,
            end: endDate,
            options: []
        )
        let sourcePredicate = HKQuery.predicateForObjects(from: source)
        let predicate = NSCompoundPredicate(
            andPredicateWithSubpredicates: [datePredicate, sourcePredicate]
        )
        let sort = NSSortDescriptor(
            key: HKSampleSortIdentifierEndDate,
            ascending: false
        )
        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: 1,
                sortDescriptors: [sort]
            ) { _, samples, _ in
                continuation.resume(returning: samples?.first?.endDate)
            }
            store.execute(query)
        }
    }

    func fetchDailyHistory(days requestedDays: Int = 30) async
        -> [DailyHealthRecord]
    {
        let days = min(max(requestedDays, 1), 90)
        let now = Date()
        let today = calendar.startOfDay(for: now)

        return await withTaskGroup(
            of: DailyHealthRecord?.self
        ) { group in
            for offset in 0..<days {
                guard let day = calendar.date(
                    byAdding: .day,
                    value: -offset,
                    to: today
                ) else {
                    continue
                }
                group.addTask {
                    await self.fetchDailyRecord(for: day, now: now)
                }
            }

            var records: [DailyHealthRecord] = []
            for await record in group {
                if let record {
                    records.append(record)
                }
            }
            return records.sorted { $0.date < $1.date }
        }
    }

    func fetchRecentTrainingLoads(days requestedDays: Int = 28) async throws
        -> [TrainingLoadSample]
    {
        let days = min(max(requestedDays, 1), 90)
        let end = Date()
        let start = calendar.date(byAdding: .day, value: -days, to: end) ?? end
        let workouts = try await fetchWorkouts(from: start, to: end)
        var results: [TrainingLoadSample] = []
        results.reserveCapacity(workouts.count)

        for workout in workouts {
            results.append(
                TrainingLoadSample(
                    id: workout.uuid.uuidString,
                    startedAt: workout.startDate,
                    endedAt: workout.endDate,
                    durationMinutes: max(
                        1,
                        Int((workout.duration / 60).rounded())
                    ),
                    source: workout.sourceRevision.source.name
                )
            )
        }
        return results.sorted { $0.endedAt < $1.endedAt }
    }

    private func fetchDailyRecord(
        for day: Date,
        now: Date
    ) async -> DailyHealthRecord? {
        guard let nextDay = calendar.date(byAdding: .day, value: 1, to: day) else {
            return nil
        }
        let end = min(nextDay, now)
        guard end > day else { return nil }
        let sleepStart = calendar.date(byAdding: .hour, value: -12, to: day) ?? day

        async let sleepMinutes: Double? = try? fetchSleepMinutes(
            from: sleepStart,
            to: end
        )
        async let hrvMilliseconds: Double? = try? fetchLatestQuantity(
            identifier: .heartRateVariabilitySDNN,
            unit: .secondUnit(with: .milli),
            from: sleepStart,
            to: end
        )
        async let restingHeartRate: Double? = try? fetchLatestQuantity(
            identifier: .restingHeartRate,
            unit: .count().unitDivided(by: .minute()),
            from: sleepStart,
            to: end
        )
        async let steps: Double? = try? fetchCumulativeQuantity(
            identifier: .stepCount,
            unit: .count(),
            from: day,
            to: end
        )
        async let activeEnergy: Double? = try? fetchCumulativeQuantity(
            identifier: .activeEnergyBurned,
            unit: .kilocalorie(),
            from: day,
            to: end
        )
        async let respiratoryRate: Double? = try? fetchLatestQuantity(
            identifier: .respiratoryRate,
            unit: .count().unitDivided(by: .minute()),
            from: sleepStart,
            to: end
        )
        // Cardio fitness is written every few weeks at best, so asking only
        // within the day would return nil for almost every day. Reach back a
        // quarter and carry the most recent reading forward.
        async let vo2Max: Double? = try? fetchLatestQuantity(
            identifier: .vo2Max,
            unit: HKUnit(from: "ml/(kg*min)"),
            from: calendar.date(byAdding: .day, value: -90, to: day) ?? day,
            to: end
        )
        async let nightlyLowHeartRate: Int? = fetchNightlyLowHeartRate(
            for: day,
            upTo: end
        )

        let resolved = await (
            sleepMinutes,
            hrvMilliseconds,
            restingHeartRate,
            steps,
            activeEnergy,
            respiratoryRate,
            vo2Max,
            nightlyLowHeartRate
        )
        let summary = LiveHealthSummary(
            sleepMinutes: resolved.0.map { Int($0.rounded()) },
            hrvMilliseconds: resolved.1.map { Int($0.rounded()) },
            // 回填同样读 heartRateVariabilitySDNN。
            hrvMethod: .sdnn,
            restingHeartRate: resolved.2.map { Int($0.rounded()) },
            steps: resolved.3.map { Int($0.rounded()) },
            activeEnergyKilocalories: resolved.4.map { Int($0.rounded()) },
            vo2Max: resolved.6
        )
        let hasData = summary.hasData || resolved.5 != nil || resolved.7 != nil
        guard hasData else { return nil }

        return DailyHealthRecord(
            date: day,
            sleepMinutes: summary.sleepMinutes,
            hrvMilliseconds: summary.hrvMilliseconds,
            hrvMethod: summary.hrvMethod,
            restingHeartRate: summary.restingHeartRate,
            nightlyLowHeartRate: resolved.7,
            steps: summary.steps,
            activeEnergyKilocalories: summary.activeEnergyKilocalories,
            respiratoryRate: resolved.5,
            vo2Max: summary.vo2Max,
            recoveryScore: DailyHealthRecord.recoveryScore(for: summary),
            sources: ["Apple Health"]
        )
    }

    private func fetchCumulativeQuantity(
        identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        from startDate: Date,
        to endDate: Date
    ) async throws -> Double? {
        guard let type = HKObjectType.quantityType(forIdentifier: identifier) else {
            throw SystemDataServiceError.missingDataType
        }
        let predicate = HKQuery.predicateForSamples(
            withStart: startDate,
            end: endDate,
            options: .strictStartDate
        )

        return try await withCheckedThrowingContinuation { continuation in
            let query = HKStatisticsQuery(
                quantityType: type,
                quantitySamplePredicate: predicate,
                options: .cumulativeSum
            ) { _, statistics, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                continuation.resume(
                    returning: statistics?.sumQuantity()?.doubleValue(for: unit)
                )
            }
            store.execute(query)
        }
    }

    private func fetchLatestQuantity(
        identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        from startDate: Date,
        to endDate: Date
    ) async throws -> Double? {
        guard let type = HKObjectType.quantityType(forIdentifier: identifier) else {
            throw SystemDataServiceError.missingDataType
        }
        let predicate = HKQuery.predicateForSamples(
            withStart: startDate,
            end: endDate,
            options: .strictStartDate
        )
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)

        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: 1,
                sortDescriptors: [sort]
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                let value = (samples?.first as? HKQuantitySample)?
                    .quantity
                    .doubleValue(for: unit)
                continuation.resume(returning: value)
            }
            store.execute(query)
        }
    }

    private func fetchLatestQuantitySample(
        identifier: HKQuantityTypeIdentifier,
        from startDate: Date,
        to endDate: Date
    ) async throws -> HKQuantitySample? {
        guard let type = HKObjectType.quantityType(forIdentifier: identifier) else {
            throw SystemDataServiceError.missingDataType
        }
        let predicate = HKQuery.predicateForSamples(
            withStart: startDate,
            end: endDate,
            options: .strictEndDate
        )
        let sort = NSSortDescriptor(
            key: HKSampleSortIdentifierEndDate,
            ascending: false
        )
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: 1,
                sortDescriptors: [sort]
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                continuation.resume(returning: samples?.first as? HKQuantitySample)
            }
            store.execute(query)
        }
    }

    /// 某一天的夜间最低心率。取数窗口比 `NightlyLowHeartRate` 的判定窗口
    /// 宽一点，让分位数在窗口边界上不至于因为少一两条样本就落空。
    private func fetchNightlyLowHeartRate(
        for day: Date,
        upTo end: Date
    ) async -> Int? {
        let startOfDay = calendar.startOfDay(for: day)
        guard
            let windowStart = calendar.date(
                byAdding: .hour,
                value: NightlyLowHeartRate.windowStartHour - 1,
                to: startOfDay
            ),
            let windowEnd = calendar.date(
                byAdding: .hour,
                value: NightlyLowHeartRate.windowEndHour + 1,
                to: startOfDay
            )
        else {
            return nil
        }
        let cappedEnd = min(windowEnd, end)
        guard cappedEnd > windowStart else { return nil }

        guard
            let samples = try? await fetchHeartRateSamples(
                from: windowStart,
                to: cappedEnd
            )
        else {
            return nil
        }
        return NightlyLowHeartRate.reading(
            from: samples,
            day: day,
            calendar: calendar
        ).map { Int($0.beatsPerMinute.rounded()) }
    }

    private func fetchHeartRateSamples(
        from startDate: Date,
        to endDate: Date
    ) async throws -> [HeartRateSample] {
        guard let type = HKObjectType.quantityType(forIdentifier: .heartRate) else {
            throw SystemDataServiceError.missingDataType
        }
        let predicate = HKQuery.predicateForSamples(
            withStart: startDate,
            end: endDate,
            options: .strictStartDate
        )
        let sort = NSSortDescriptor(
            key: HKSampleSortIdentifierEndDate,
            ascending: true
        )
        let unit = HKUnit.count().unitDivided(by: .minute())

        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: [sort]
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                let readings = (samples as? [HKQuantitySample] ?? []).map {
                    HeartRateSample(
                        beatsPerMinute: $0.quantity.doubleValue(for: unit),
                        observedAt: $0.endDate
                    )
                }
                continuation.resume(returning: readings)
            }
            store.execute(query)
        }
    }

    private func fetchWorkouts(
        from startDate: Date,
        to endDate: Date
    ) async throws -> [HKWorkout] {
        let predicate = HKQuery.predicateForSamples(
            withStart: startDate,
            end: endDate,
            options: .strictStartDate
        )
        let sort = NSSortDescriptor(
            key: HKSampleSortIdentifierEndDate,
            ascending: true
        )
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: HKObjectType.workoutType(),
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: [sort]
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                continuation.resume(returning: samples as? [HKWorkout] ?? [])
            }
            store.execute(query)
        }
    }

    private func fetchLatestQuantity(
        type: HKQuantityType,
        unit: HKUnit,
        predicate: NSPredicate
    ) async throws -> Double? {
        let sort = NSSortDescriptor(
            key: HKSampleSortIdentifierEndDate,
            ascending: false
        )
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: 1,
                sortDescriptors: [sort]
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                let value = (samples?.first as? HKQuantitySample)?
                    .quantity
                    .doubleValue(for: unit)
                continuation.resume(returning: value)
            }
            store.execute(query)
        }
    }

    private func fetchSleepMinutes(from startDate: Date, to endDate: Date) async throws -> Double? {
        guard let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else {
            throw SystemDataServiceError.missingDataType
        }
        let predicate = HKQuery.predicateForSamples(
            withStart: startDate,
            end: endDate,
            options: []
        )
        let asleepValues: Set<Int> = [
            HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue,
            HKCategoryValueSleepAnalysis.asleepCore.rawValue,
            HKCategoryValueSleepAnalysis.asleepDeep.rawValue,
            HKCategoryValueSleepAnalysis.asleepREM.rawValue,
        ]

        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: nil
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }

                let matchingSamples = (samples as? [HKCategorySample])?
                    .filter { asleepValues.contains($0.value) } ?? []
                guard !matchingSamples.isEmpty else {
                    continuation.resume(returning: nil)
                    return
                }
                // 相加会把重叠区间重复计数：同一夜常被多个来源各写一份
                // （Fitbit 写整段 asleepUnspecified，又写 core/deep/REM 分期，
                // 再叠上别的 App）。只算并集长度，不算各段之和。
                let minutes = SleepSegmentMerge.unionMinutes(
                    matchingSamples.map { ($0.startDate, $0.endDate) }
                )
                continuation.resume(returning: Double(minutes))
            }
            store.execute(query)
        }
    }

    private func fetchSleepSegments(
        from startDate: Date,
        to endDate: Date
    ) async throws -> [SleepStageSegment] {
        guard let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else {
            throw SystemDataServiceError.missingDataType
        }
        let predicate = HKQuery.predicateForSamples(
            withStart: startDate,
            end: endDate,
            options: []
        )
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: [
                    NSSortDescriptor(
                        key: HKSampleSortIdentifierStartDate,
                        ascending: true
                    ),
                ]
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                let mapped: [SleepStageSegment] =
                    (samples as? [HKCategorySample])?.compactMap { sample in
                    let stage: SleepStageKind?
                    switch sample.value {
                    case HKCategoryValueSleepAnalysis.awake.rawValue:
                        stage = .awake
                    case HKCategoryValueSleepAnalysis.asleepDeep.rawValue:
                        stage = .deep
                    case HKCategoryValueSleepAnalysis.asleepREM.rawValue:
                        stage = .rem
                    case HKCategoryValueSleepAnalysis.asleepCore.rawValue,
                         HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue:
                        stage = .core
                    default:
                        stage = nil
                    }
                    guard let stage else { return nil }
                    return SleepStageSegment(
                        id: sample.uuid,
                        stage: stage,
                        start: sample.startDate,
                        end: sample.endDate
                    )
                } ?? []
                continuation.resume(returning: mapped)
            }
            store.execute(query)
        }
    }

}

actor EventKitService: CalendarDataProviding {
    static let shared = EventKitService()

    private let store = EKEventStore()
    private let calendar = Calendar.autoupdatingCurrent

    func requestAuthorization() async throws {
        let granted = try await store.requestFullAccessToEvents()
        guard granted else {
            throw SystemDataServiceError.permissionDenied
        }
    }

    func fetchTodaySummary() async throws -> LiveCalendarSummary {
        let now = Date()
        let startOfDay = calendar.startOfDay(for: now)
        guard
            let endOfDay = calendar.date(byAdding: .day, value: 1, to: startOfDay),
            let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: startOfDay)
        else {
            return LiveCalendarSummary(
                totalEvents: 0,
                eventsBeforeNoon: 0,
                nextEventTitle: nil,
                nextEventStart: nil
            )
        }

        let predicate = store.predicateForEvents(
            withStart: startOfDay,
            end: endOfDay,
            calendars: nil
        )
        let events = store.events(matching: predicate)
            .filter { !$0.isAllDay }
            .sorted { $0.startDate < $1.startDate }
        let nextEvent = events.first { $0.endDate >= now }

        return LiveCalendarSummary(
            totalEvents: events.count,
            eventsBeforeNoon: events.filter { $0.startDate < noon }.count,
            nextEventTitle: nextEvent?.title,
            nextEventStart: nextEvent?.startDate
        )
    }

    /// Today's timed events for the timeline. Checks authorization instead of
    /// requesting it, so background refreshes can never trigger a prompt.
    func timelineEventsIfAuthorized(for day: Date = Date()) -> [CalendarTimelineEvent] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            return []
        }
        let startOfDay = calendar.startOfDay(for: day)
        guard let endOfDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) else {
            return []
        }
        let predicate = store.predicateForEvents(
            withStart: startOfDay,
            end: endOfDay,
            calendars: nil
        )
        return store.events(matching: predicate)
            .filter { !$0.isAllDay }
            .sorted { $0.startDate < $1.startDate }
            .map { event in
                CalendarTimelineEvent(
                    id: event.eventIdentifier
                        ?? "\(event.title ?? "日程"):\(event.startDate.timeIntervalSince1970)",
                    title: event.title ?? L("svc.system.defaultEventTitle"),
                    startedAt: event.startDate,
                    endedAt: event.endDate,
                    attendeeNames: event.attendees?
                        .compactMap { $0.name?.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                        .reduce(into: []) { names, name in
                            if !names.contains(name) { names.append(name) }
                        } ?? []
                )
            }
    }
}

@MainActor
final class WellnessReminderNotificationService {
    private static let adaptiveStressIdentifier = "pulse.reminder.stress.adaptive"
    private static let dailyBriefingIdentifier = "pulse.reminder.daily-briefing"
    /// 每类节点各占一个 identifier。共用一个的话，晚上那条步数节点会把
    /// 早上那条睡眠节点从通知中心里顶掉——两条说的不是一件事。
    private static func milestoneIdentifier(_ milestone: HealthMilestone) -> String {
        "pulse.reminder.milestone.\(milestone.rawValue)"
    }
    private let center: UNUserNotificationCenter

    init(center: UNUserNotificationCenter = .current()) {
        self.center = center
    }

    func setEnabled(
        _ enabled: Bool,
        for kind: WellnessReminderKind,
        customSlots: [WellnessReminderSlot]? = nil
    ) async throws -> Bool {
        let slots = customSlots ?? WellnessReminderPlan.slots(for: kind)
        let identifiers = slots.map(\.id)
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
        if kind == .stress {
            center.removePendingNotificationRequests(
                withIdentifiers: [Self.adaptiveStressIdentifier]
            )
            center.removeDeliveredNotifications(
                withIdentifiers: [Self.adaptiveStressIdentifier]
            )
        }

        guard enabled else {
            return false
        }

        let settings = await center.notificationSettings()
        let authorized: Bool
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            authorized = true
        case .notDetermined:
            authorized = try await center.requestAuthorization(options: [.alert, .sound])
        case .denied:
            authorized = false
        @unknown default:
            authorized = false
        }

        guard authorized else {
            return false
        }

        for slot in slots {
            let content = UNMutableNotificationContent()
            content.title = slot.title
            content.body = slot.body
            content.sound = .default
            content.threadIdentifier = "pulse.wellness.\(kind.rawValue)"
            content.userInfo = Self.routingPayload(
                for: kind,
                origin: .localRule,
                providerLabel: nil
            )

            var components = DateComponents()
            components.weekday = slot.weekday
            components.hour = slot.hour
            components.minute = slot.minute
            let trigger = UNCalendarNotificationTrigger(
                dateMatching: components,
                repeats: true
            )
            try await center.add(
                UNNotificationRequest(
                    identifier: slot.id,
                    content: content,
                    trigger: trigger
                )
            )
        }

        return true
    }

    func scheduleAdaptiveStressReminder(
        title: String,
        body: String,
        origin: DeliveredReminder.CopyOrigin = .localRule,
        providerLabel: String? = nil
    ) async throws -> Bool {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            break
        case .notDetermined, .denied:
            return false
        @unknown default:
            return false
        }

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.threadIdentifier = "pulse.wellness.stress"
        content.userInfo = Self.routingPayload(
            for: .stress,
            origin: origin,
            providerLabel: providerLabel
        )

        center.removePendingNotificationRequests(
            withIdentifiers: [Self.adaptiveStressIdentifier]
        )
        try await center.add(
            UNNotificationRequest(
                identifier: Self.adaptiveStressIdentifier,
                content: content,
                trigger: UNTimeIntervalNotificationTrigger(
                    timeInterval: 1,
                    repeats: false
                )
            )
        )
        return true
    }

    var adaptiveStressRequestIdentifier: String {
        Self.adaptiveStressIdentifier
    }

    var dailyBriefingRequestIdentifier: String {
        Self.dailyBriefingIdentifier
    }

    func milestoneRequestIdentifier(for milestone: HealthMilestone) -> String {
        Self.milestoneIdentifier(milestone)
    }

    /// 一条节点通知。内容当场算出来，所以和简报一样用 1 秒后触发——
    /// 这条推送的全部价值就在于它说的是刚同步进来的那个数。
    func scheduleMilestone(
        _ milestone: HealthMilestone,
        title: String,
        body: String,
        origin: DeliveredReminder.CopyOrigin = .localRule,
        providerLabel: String? = nil
    ) async throws -> Bool {
        guard await isAuthorized() else { return false }

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.threadIdentifier = "pulse.wellness.milestone"
        content.userInfo = Self.routingPayload(
            for: .milestone,
            origin: origin,
            providerLabel: providerLabel
        )

        let identifier = Self.milestoneIdentifier(milestone)
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        try await center.add(
            UNNotificationRequest(
                identifier: identifier,
                content: content,
                trigger: UNTimeIntervalNotificationTrigger(
                    timeInterval: 1,
                    repeats: false
                )
            )
        )
        return true
    }

    /// 删除全部数据时用：把这个 App 排队和已投递的通知一次清空。
    /// 逐个 identifier 删容易漏（简报、自适应压力、各时段水/久坐 slot 都各有 id），
    /// 全量清是唯一不会留下孤儿通知的做法。
    func removeAllScheduledAndDeliveredNotifications() {
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
    }

    /// 每日简报。内容当场算出来，所以用 1 秒后触发而不是日历闹钟——
    /// 日历闹钟只能带一段写死的文案，而这条通知的全部价值就在于它
    /// 说的是今天的数据和今天的天气。
    func scheduleDailyBriefing(
        _ briefing: DailyBriefing
    ) async throws -> Bool {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            break
        case .notDetermined, .denied:
            return false
        @unknown default:
            return false
        }

        let content = UNMutableNotificationContent()
        content.title = briefing.title
        content.body = briefing.body
        content.sound = .default
        content.threadIdentifier = "pulse.wellness.daily-briefing"
        content.userInfo = Self.routingPayload(
            for: .dailyBriefing,
            origin: briefing.origin,
            providerLabel: briefing.providerLabel
        )

        center.removePendingNotificationRequests(
            withIdentifiers: [Self.dailyBriefingIdentifier]
        )
        try await center.add(
            UNNotificationRequest(
                identifier: Self.dailyBriefingIdentifier,
                content: content,
                trigger: UNTimeIntervalNotificationTrigger(
                    timeInterval: 1,
                    repeats: false
                )
            )
        )
        return true
    }

    /// 通知权限的当前状态。每日简报要用它来决定「值不值得先花钱跑一次
    /// 分析」——没有通知权限时，跑完也送不出去。
    func isAuthorized() async -> Bool {
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: true
        case .notDetermined, .denied: false
        @unknown default: false
        }
    }

    @discardableResult
    func requestAuthorizationIfNeeded() async -> Bool {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .notDetermined:
            return (try? await center.requestAuthorization(
                options: [.alert, .sound]
            )) ?? false
        case .denied:
            return false
        @unknown default:
            return false
        }
    }

    /// 通知中心的代理要在 App 启动时装好，否则点开通知只是把 App 拉起来。
    func installRouter(_ router: WellnessReminderNotificationRouter) {
        center.delegate = router
    }

    /// 系统通知中心里还留着的提醒。
    ///
    /// 固定时段的喝水和久坐提醒是交给系统按日历触发的，响的时候 App
    /// 多半没在运行——回到前台读一遍系统实际送达了什么，比照着时刻表
    /// 假设「应该已经响过」诚实得多。
    func deliveredReminders() async -> [DeliveredReminder] {
        await center.deliveredNotifications().compactMap { notification in
            let request = notification.request
            let info = request.content.userInfo
            guard
                let rawKind = info[ReminderNotificationUserInfoKey.kind] as? String,
                let kind = WellnessReminderKind(rawValue: rawKind)
            else {
                // 别人家的通知，或者旧版本排的、没有路由信息的那批。
                return nil
            }
            let origin = (info[ReminderNotificationUserInfoKey.origin] as? String)
                .flatMap(DeliveredReminder.CopyOrigin.init(rawValue:)) ?? .localRule
            return DeliveredReminder(
                requestIdentifier: request.identifier,
                kind: kind,
                title: request.content.title,
                body: request.content.body,
                deliveredAt: notification.date,
                origin: origin,
                providerLabel: info[
                    ReminderNotificationUserInfoKey.providerLabel
                ] as? String
            )
        }
    }

    private static func routingPayload(
        for kind: WellnessReminderKind,
        origin: DeliveredReminder.CopyOrigin,
        providerLabel: String?
    ) -> [String: String] {
        var payload = [
            ReminderNotificationUserInfoKey.kind: kind.rawValue,
            ReminderNotificationUserInfoKey.destination:
                kind.notificationDestination.rawValue,
            ReminderNotificationUserInfoKey.origin: origin.rawValue,
        ]
        if origin == .agentAssisted, let providerLabel, !providerLabel.isEmpty {
            payload[ReminderNotificationUserInfoKey.providerLabel] = providerLabel
        }
        return payload
    }
}

/// 点开一条提醒之后把用户送到该去的地方。
///
/// 没有这个代理时，点开通知只是把 App 拉起来停在上次的位置：用户读到
/// 「先停一分钟放慢呼吸」，点进来却要自己去运动页找呼吸练习。
final class WellnessReminderNotificationRouter: NSObject,
    UNUserNotificationCenterDelegate {
    private let handler: @MainActor @Sendable (
        WellnessReminderKind,
        WellnessReminderDestination
    ) -> Void

    init(
        handler: @escaping @MainActor @Sendable (
            WellnessReminderKind,
            WellnessReminderDestination
        ) -> Void
    ) {
        self.handler = handler
        super.init()
    }

    /// App 正开着的时候也照常展示横幅。压力提醒是即时触发的，
    /// 静默掉等于这次异常从没提示过。
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let info = response.notification.request.content.userInfo
        guard
            let rawKind = info[ReminderNotificationUserInfoKey.kind] as? String,
            let kind = WellnessReminderKind(rawValue: rawKind)
        else {
            return
        }
        let destination = (
            info[ReminderNotificationUserInfoKey.destination] as? String
        )
        .flatMap(WellnessReminderDestination.init(rawValue:))
            ?? kind.notificationDestination
        await MainActor.run { [handler] in
            handler(kind, destination)
        }
    }
}

enum AppEnvironment {
    static var stateStore: AsterStateFileStore {
        let baseURL = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        let directory = baseURL.appending(
            path: "Aster",
            directoryHint: .isDirectory
        )
        let protectedURL = directory.appending(path: "state.pulse")
        let legacyURL = directory.appending(path: "state.json")
        if
            !FileManager.default.fileExists(atPath: protectedURL.path()),
            FileManager.default.fileExists(atPath: legacyURL.path())
        {
            try? FileManager.default.moveItem(at: legacyURL, to: protectedURL)
        }
        return AsterStateFileStore(
            fileURL: protectedURL,
            encryptionKey: SecureLocalData.stateEncryptionKey()
        )
    }

    /// 原始信封仓库。和状态文件同一个目录：同一份文件保护、同一条
    /// 「删除全部数据」的清理路径，不给自己再造一个要单独记得保护的地方。
    static var rawEnvelopeStore: RawEnvelopeStore {
        RawEnvelopeStore(
            containerURL: stateStore.fileURL.deletingLastPathComponent()
        )
    }

    /// 餐食识别刻意和 `backendConfiguration` 分开配。
    ///
    /// `PULSE_DIARY_API_BASE_URL` 一旦非空，`LiveDataCoordinator` 每次刷新
    /// 都会自动把睡眠、HRV、静息心率、步数和日程摘要 POST 给 `/v1/insights/daily`
    /// ——而 docs/google-oauth-verification.md 里对 Google 的书面承诺是
    /// 「该值在 Debug 与 Release 默认均为空，不会自动上传健康摘要」。
    /// 餐食照片是用户按一次按钮发一次的东西，不该顺手把那条自动上传的路
    /// 一起打开，所以它有自己的地址。
    static var mealVisionConfiguration: BackendConfiguration? {
        let value = Bundle.main.object(
            forInfoDictionaryKey: "PULSE_DIARY_MEAL_VISION_URL"
        ) as? String ?? ""
        let token = Bundle.main.object(
            forInfoDictionaryKey: "PULSE_DIARY_APP_TOKEN"
        ) as? String
        return BackendConfiguration(baseURLString: value, appAccessToken: token)
    }

    static var backendConfiguration: BackendConfiguration? {
        let value = Bundle.main.object(
            forInfoDictionaryKey: "PULSE_DIARY_API_BASE_URL"
        ) as? String ?? ""
        let token = Bundle.main.object(
            forInfoDictionaryKey: "PULSE_DIARY_APP_TOKEN"
        ) as? String
        return BackendConfiguration(baseURLString: value, appAccessToken: token)
    }

    static var backendHost: String? {
        guard let url = backendConfiguration?.baseURL, let host = url.host else {
            return nil
        }
        if let port = url.port {
            return "\(host):\(port)"
        }
        return host
    }

    static var googleHealthDirectConfiguration: GoogleHealthDirectConfiguration? {
        let clientID = Bundle.main.object(
            forInfoDictionaryKey: "PULSE_DIARY_GOOGLE_HEALTH_CLIENT_ID"
        ) as? String ?? ""
        let callbackScheme = Bundle.main.object(
            forInfoDictionaryKey: "PULSE_DIARY_GOOGLE_HEALTH_CALLBACK_SCHEME"
        ) as? String ?? ""
        return GoogleHealthDirectConfiguration(
            clientID: clientID,
            callbackScheme: callbackScheme
        )
    }

    @MainActor
    static func makeGoogleHealthService() -> GoogleHealthService? {
        GoogleHealthService.deleteLegacyGatewaySession()
        return googleHealthDirectConfiguration.map {
            GoogleHealthService(configuration: $0)
        }
    }

    static func makeLiveCoordinator() -> LiveDataCoordinator {
        let backend = backendConfiguration.map(AsterAPIClient.init(configuration:))
        return LiveDataCoordinator(
            healthProvider: HealthKitService.shared,
            calendarProvider: EventKitService.shared,
            backend: backend
        )
    }
}
