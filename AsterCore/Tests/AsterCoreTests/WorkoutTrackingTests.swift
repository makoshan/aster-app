import Foundation
import Testing
@testable import AsterCore

@Suite("Workout tracking")
struct WorkoutTrackingTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("outdoor cycling uses speed and survives session completion")
    func outdoorCyclingUsesSpeed() throws {
        #expect(WorkoutActivityKind.outdoorRide.displayName == "户外骑行")
        #expect(WorkoutActivityKind.outdoorRide.primaryMetric == .speed)

        let session = WorkoutSessionAccumulator(
            activity: .outdoorRide,
            startedAt: start
        )
        let workout = try session.finish(at: start.addingTimeInterval(1_800))

        #expect(workout.activity == .outdoorRide)
    }

    @Test("心率设备来源能按显式英语显示")
    func heartRateSourceUsesExplicitEnglish() {
        #expect(WorkoutHeartRateSource.fitbitBluetooth.displayName(language: .english) == "Fitbit Bluetooth")
        #expect(WorkoutHeartRateSource.healthKit.displayName(language: .english) == "Apple Health")
        #expect(WorkoutHeartRateSource.externalSensor.displayName(language: .english) == "External heart-rate sensor")
        #expect(WorkoutHeartRateSource.unknown.displayName(language: .english) == "Unknown device")
    }

    @Test("cycling summary reports average speed instead of pace")
    func cyclingSummaryReportsAverageSpeed() {
        let workout = RecordedWorkout(
            activity: .outdoorRide,
            startedAt: start,
            endedAt: start.addingTimeInterval(1_800),
            activeDuration: 1_800,
            elapsedDuration: 1_800,
            distanceMeters: 10_000,
            route: [],
            heartRateSamples: [],
            averageHeartRateBPM: 128,
            maximumHeartRateBPM: 151
        )

        #expect(workout.averageSpeedKilometersPerHour == 20)
        #expect(workout.minimizedAISummary.averageSpeedKilometersPerHour == 20)
        #expect(workout.minimizedAISummary.averagePaceSecondsPerKilometer == nil)
    }

    @Test("paused time is excluded from active duration")
    func pausedTimeIsExcluded() throws {
        var session = WorkoutSessionAccumulator(startedAt: start)

        session.pause(at: start.addingTimeInterval(60))
        session.resume(at: start.addingTimeInterval(180))
        let workout = try session.finish(at: start.addingTimeInterval(240))

        #expect(workout.activeDuration == 120)
        #expect(workout.elapsedDuration == 240)
    }

    @Test("route rejects inaccurate and out-of-order locations")
    func routeFilteringIsDeterministic() throws {
        var session = WorkoutSessionAccumulator(startedAt: start)

        let acceptedFirst = session.addRoutePoint(.init(
            timestamp: start.addingTimeInterval(1),
            latitude: 22.54310,
            longitude: 114.05790,
            altitudeMeters: 8,
            horizontalAccuracyMeters: 9
        ))
        let rejectedInaccurate = session.addRoutePoint(.init(
            timestamp: start.addingTimeInterval(2),
            latitude: 22.54320,
            longitude: 114.05800,
            altitudeMeters: 8,
            horizontalAccuracyMeters: 80
        ))
        let rejectedOld = session.addRoutePoint(.init(
            timestamp: start,
            latitude: 22.54300,
            longitude: 114.05780,
            altitudeMeters: 8,
            horizontalAccuracyMeters: 8
        ))
        let acceptedSecond = session.addRoutePoint(.init(
            timestamp: start.addingTimeInterval(12),
            latitude: 22.54400,
            longitude: 114.05880,
            altitudeMeters: 9,
            horizontalAccuracyMeters: 7
        ))

        #expect(acceptedFirst)
        #expect(!rejectedInaccurate)
        #expect(!rejectedOld)
        #expect(acceptedSecond)

        let workout = try session.finish(at: start.addingTimeInterval(20))
        #expect(workout.route.count == 2)
        #expect(workout.distanceMeters > 100)
        #expect(workout.distanceMeters < 200)
    }

    @Test("missing heart rate stays absent instead of becoming zero")
    func missingHeartRateStaysAbsent() throws {
        let session = WorkoutSessionAccumulator(startedAt: start)
        let workout = try session.finish(at: start.addingTimeInterval(90))

        #expect(workout.averageHeartRateBPM == nil)
        #expect(workout.maximumHeartRateBPM == nil)
        #expect(workout.heartRateSamples.isEmpty)
    }

    @Test("successful workout persistence produces success feedback")
    func successfulPersistenceProducesSuccessFeedback() {
        #expect(WorkoutCompletionFeedback.forPersistence(succeeded: true) == .success)
    }

    @Test("failed workout persistence produces error feedback")
    func failedPersistenceProducesErrorFeedback() {
        #expect(WorkoutCompletionFeedback.forPersistence(succeeded: false) == .error)
    }

    @Test("workout duration targets validate and use active time")
    func workoutDurationTargetsUseActiveTime() throws {
        #expect(WorkoutDurationTarget(minutes: 4) == nil)
        let target = try #require(WorkoutDurationTarget(minutes: 30))

        #expect(target.remaining(after: 600) == 1_200)
        #expect(!target.isReached(after: 1_799))
        #expect(target.isReached(after: 1_800))
        #expect(target.remaining(after: 2_000) == 0)
    }

    @Test("suspected end never fires before the minimum workout duration")
    func suspectedEndRequiresMinimumDuration() {
        var detector = WorkoutEndDetector(activity: .outdoorRun)
        let first = start.addingTimeInterval(100)
        _ = detector.evaluate(.init(
            timestamp: first,
            activeDuration: 100,
            distanceMeters: 1_000,
            speedMetersPerSecond: 0,
            speedSampleDate: first,
            motion: .stationary,
            heartRateBPM: 130,
            heartRateSampleDate: first
        ))

        let candidate = detector.evaluate(.init(
            timestamp: first.addingTimeInterval(300),
            activeDuration: 400,
            distanceMeters: 1_005,
            speedMetersPerSecond: 0,
            speedSampleDate: first.addingTimeInterval(300),
            motion: .stationary,
            heartRateBPM: 100,
            heartRateSampleDate: first.addingTimeInterval(300)
        ))

        #expect(candidate == nil)
    }

    @Test("stationary runner with no GPS progress becomes a candidate")
    func stationaryRunnerBecomesCandidate() throws {
        var detector = WorkoutEndDetector(activity: .outdoorRun)
        let first = start.addingTimeInterval(480)
        _ = detector.evaluate(.init(
            timestamp: first,
            activeDuration: 480,
            distanceMeters: 2_000,
            speedMetersPerSecond: 0.2,
            speedSampleDate: first,
            motion: .stationary,
            heartRateBPM: nil,
            heartRateSampleDate: nil
        ))

        let result = detector.evaluate(.init(
            timestamp: first.addingTimeInterval(180),
            activeDuration: 660,
            distanceMeters: 2_020,
            speedMetersPerSecond: 0.1,
            speedSampleDate: first.addingTimeInterval(180),
            motion: .stationary,
            heartRateBPM: nil,
            heartRateSampleDate: nil
        ))
        let candidate = try #require(result)

        #expect(candidate.reason == .stationary)
        #expect(detector.evaluate(.init(
            timestamp: first.addingTimeInterval(181),
            activeDuration: 661,
            distanceMeters: 2_020,
            speedMetersPerSecond: 0,
            speedSampleDate: first.addingTimeInterval(181),
            motion: .stationary,
            heartRateBPM: nil,
            heartRateSampleDate: nil
        )) == nil)
    }

    @Test("stale heart rate cannot support suspected end")
    func staleHeartRateCannotSupportSuspectedEnd() {
        var detector = WorkoutEndDetector(activity: .outdoorRun)
        let first = start.addingTimeInterval(480)
        _ = detector.evaluate(.init(
            timestamp: first,
            activeDuration: 480,
            distanceMeters: 2_000,
            speedMetersPerSecond: 0,
            speedSampleDate: first,
            motion: .unknown,
            heartRateBPM: 145,
            heartRateSampleDate: first
        ))

        let candidate = detector.evaluate(.init(
            timestamp: first.addingTimeInterval(180),
            activeDuration: 660,
            distanceMeters: 2_010,
            speedMetersPerSecond: nil,
            speedSampleDate: nil,
            motion: .unknown,
            heartRateBPM: 110,
            heartRateSampleDate: first
        ))

        #expect(candidate == nil)
    }

    @Test("fresh heart-rate cooldown can support GPS no-progress")
    func freshHeartRateCooldownSupportsNoProgress() throws {
        var detector = WorkoutEndDetector(activity: .outdoorRun)
        let first = start.addingTimeInterval(480)
        _ = detector.evaluate(.init(
            timestamp: first,
            activeDuration: 480,
            distanceMeters: 2_000,
            speedMetersPerSecond: 0.2,
            speedSampleDate: first,
            motion: .unknown,
            heartRateBPM: 145,
            heartRateSampleDate: first
        ))
        let now = first.addingTimeInterval(180)

        let result = detector.evaluate(.init(
            timestamp: now,
            activeDuration: 660,
            distanceMeters: 2_010,
            speedMetersPerSecond: 0.1,
            speedSampleDate: now,
            motion: .unknown,
            heartRateBPM: 118,
            heartRateSampleDate: now
        ))
        let candidate = try #require(result)

        #expect(candidate.reason == .heartRateCooldown)
    }

    @Test("continuing suppresses suspected-end detection for ten minutes")
    func continuingSuppressesSuspectedEnd() {
        var detector = WorkoutEndDetector(activity: .outdoorRun)
        let first = start.addingTimeInterval(480)
        detector.continueWorkout(at: first)
        _ = detector.evaluate(.init(
            timestamp: first.addingTimeInterval(300),
            activeDuration: 780,
            distanceMeters: 2_000,
            speedMetersPerSecond: 0,
            speedSampleDate: first.addingTimeInterval(300),
            motion: .stationary,
            heartRateBPM: nil,
            heartRateSampleDate: nil
        ))

        let candidate = detector.evaluate(.init(
            timestamp: first.addingTimeInterval(599),
            activeDuration: 1_079,
            distanceMeters: 2_005,
            speedMetersPerSecond: 0,
            speedSampleDate: first.addingTimeInterval(599),
            motion: .stationary,
            heartRateBPM: nil,
            heartRateSampleDate: nil
        ))

        #expect(candidate == nil)
    }

    @Test("heart-rate aggregate uses only valid samples")
    func heartRateAggregation() throws {
        var session = WorkoutSessionAccumulator(startedAt: start)

        let acceptedFirst = session.addHeartRateSample(.init(
            timestamp: start.addingTimeInterval(10),
            beatsPerMinute: 132,
            source: .healthKit
        ))
        let rejectedZero = session.addHeartRateSample(.init(
            timestamp: start.addingTimeInterval(11),
            beatsPerMinute: 0,
            source: .healthKit
        ))
        let acceptedSecond = session.addHeartRateSample(.init(
            timestamp: start.addingTimeInterval(20),
            beatsPerMinute: 148,
            source: .externalSensor
        ))

        #expect(acceptedFirst)
        #expect(!rejectedZero)
        #expect(acceptedSecond)

        let workout = try session.finish(at: start.addingTimeInterval(60))
        #expect(workout.averageHeartRateBPM == 140)
        #expect(workout.maximumHeartRateBPM == 148)
    }

    @Test("AI summary omits raw route and sample timestamps")
    func aiSummaryIsMinimized() throws {
        var session = WorkoutSessionAccumulator(startedAt: start)
        _ = session.addRoutePoint(.init(
            timestamp: start.addingTimeInterval(2),
            latitude: 22.54310,
            longitude: 114.05790,
            altitudeMeters: 8,
            horizontalAccuracyMeters: 9
        ))
        _ = session.addRoutePoint(.init(
            timestamp: start.addingTimeInterval(20),
            latitude: 22.54400,
            longitude: 114.05880,
            altitudeMeters: 9,
            horizontalAccuracyMeters: 7
        ))
        _ = session.addHeartRateSample(.init(
            timestamp: start.addingTimeInterval(10),
            beatsPerMinute: 132,
            source: .healthKit
        ))

        let workout = try session.finish(at: start.addingTimeInterval(120))
        let summary = workout.minimizedAISummary
        let encoded = String(
            decoding: try JSONEncoder().encode(summary),
            as: UTF8.self
        )

        #expect(summary.distanceMeters > 100)
        #expect(summary.averageHeartRateBPM == 132)
        #expect(!encoded.contains("22.543"))
        #expect(!encoded.contains("114.057"))
        #expect(!encoded.contains("1800000010"))
    }

    @Test("saved state keeps workouts and legacy state defaults to none")
    func statePersistenceIsBackwardCompatible() throws {
        let session = WorkoutSessionAccumulator(startedAt: start)
        let workout = try session.finish(at: start.addingTimeInterval(120))
        var state = AsterState.production

        state.addWorkout(workout)
        #expect(state.workouts == [workout])
        #expect(state.timeline.last?.kind == .movement)

        let encoded = try JSONEncoder().encode(state)
        var legacyObject = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        legacyObject.removeValue(forKey: "workouts")
        let legacyData = try JSONSerialization.data(withJSONObject: legacyObject)
        let decodedLegacy = try JSONDecoder().decode(
            AsterState.self,
            from: legacyData
        )

        #expect(decodedLegacy.workouts.isEmpty)
    }

    @Test("Bluetooth heart-rate parser supports 8-bit and 16-bit BPM")
    func bluetoothHeartRateValueFormats() throws {
        let eightBit = try #require(
            BluetoothHeartRateMeasurement.parse(Data([0x00, 72]))
        )
        let sixteenBit = try #require(
            BluetoothHeartRateMeasurement.parse(Data([0x01, 0x2C, 0x01]))
        )

        #expect(eightBit.beatsPerMinute == 72)
        #expect(sixteenBit.beatsPerMinute == 300)
    }

    @Test("Bluetooth heart-rate parser preserves optional energy and RR intervals")
    func bluetoothHeartRateOptionalFields() throws {
        let measurement = try #require(
            BluetoothHeartRateMeasurement.parse(
                Data([0x18, 75, 0x34, 0x12, 0x00, 0x04])
            )
        )

        #expect(measurement.beatsPerMinute == 75)
        #expect(measurement.energyExpendedKilojoules == 0x1234)
        #expect(measurement.rrIntervalsSeconds == [1.0])
        #expect(BluetoothHeartRateMeasurement.parse(Data([0x01, 0x48])) == nil)
    }
}
