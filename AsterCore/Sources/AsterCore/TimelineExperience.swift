import Foundation

public enum TimelineExperienceSemantic: Equatable, Sendable {
    case sleep
    case meal
    case calendar
    case movement
    case caffeine
    /// A stretch the body spent still. Deliberately not `.movement`: the
    /// timeline's「活动」counter must not grow because someone sat longer.
    case sedentary
    /// A mood the user recorded by hand. Not `.calendar` for the same reason
    /// stillness is not `.movement` — a feeling is not an appointment.
    case mood

    fileprivate init(timelineKind: TimelineKind) {
        switch timelineKind {
        case .meal: self = .meal
        case .calendar: self = .calendar
        case .movement: self = .movement
        case .caffeine: self = .caffeine
        }
    }
}

/// A read-only timeline row assembled from evidence the app already has.
/// Generated experiences are deliberately transient: they are rebuilt from
/// HealthKit or local records and never masquerade as something the user
/// explicitly logged.
public struct TimelineExperience: Identifiable, Equatable, Sendable {
    public let id: String
    public let timestamp: Date
    public let endedAt: Date?
    public let kind: TimelineKind
    public let semantic: TimelineExperienceSemantic
    public let title: String
    public let subtitle: String
    public let trailing: String?
    public let source: String?
    public let isAutomatic: Bool
    public let storedEventID: UUID?
    public let attendeeNames: [String]
    /// Set only on mood rows. They are user-logged but do not live in
    /// `timeline`, so without their own handle the delete menu could not
    /// reach them and a mis-tapped feeling would be permanent.
    public let moodCheckInID: UUID?

    public init(
        id: String,
        timestamp: Date,
        endedAt: Date? = nil,
        kind: TimelineKind,
        semantic: TimelineExperienceSemantic? = nil,
        title: String,
        subtitle: String,
        trailing: String? = nil,
        source: String? = nil,
        isAutomatic: Bool,
        storedEventID: UUID? = nil,
        attendeeNames: [String] = [],
        moodCheckInID: UUID? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.endedAt = endedAt
        self.kind = kind
        self.semantic = semantic ?? TimelineExperienceSemantic(timelineKind: kind)
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
        self.source = source
        self.isAutomatic = isAutomatic
        self.storedEventID = storedEventID
        self.attendeeNames = attendeeNames
        self.moodCheckInID = moodCheckInID
    }

    public init(stored event: TimelineEvent) {
        self.init(
            id: "stored:\(event.id.uuidString.lowercased())",
            timestamp: event.timestamp,
            kind: event.kind,
            title: event.title,
            subtitle: event.subtitle,
            trailing: event.trailing,
            source: nil,
            isAutomatic: false,
            storedEventID: event.id
        )
    }
}

/// A calendar entry the app read from the user's own calendar for one day,
/// carried into the timeline as an automatic experience.
public struct CalendarTimelineEvent: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let startedAt: Date
    public let endedAt: Date
    public let attendeeNames: [String]

    public init(
        id: String,
        title: String,
        startedAt: Date,
        endedAt: Date,
        attendeeNames: [String] = []
    ) {
        self.id = id
        self.title = title
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.attendeeNames = attendeeNames
    }
}

/// Details assembled only when a timeline row is opened. It reuses local
/// records and never persists calendar participants or inferred stress labels.
public struct TimelineEventDetail: Equatable, Sendable {
    public let mealRecord: MealRecord?
    public let attendeeNames: [String]
    public let durationMinutes: Int?
    public let sedentaryOverlapMinutes: Int?
    public let heartRateRangeBPM: ClosedRange<Int>?
    public let averageHeartRateBPM: Int?
    public let sedentaryBaselineBPM: Int?

    public static func make(
        event: TimelineExperience,
        state: AsterState
    ) -> TimelineEventDetail {
        let mealRecord = event.semantic == .meal
            ? state.mealRecords.first {
                $0.title == event.title
                    && abs($0.timestamp.timeIntervalSince(event.timestamp)) < 1
            }
            : nil
        guard event.semantic == .calendar,
              let endedAt = event.endedAt,
              endedAt > event.timestamp
        else {
            return TimelineEventDetail(
                mealRecord: mealRecord,
                attendeeNames: event.attendeeNames,
                durationMinutes: nil,
                sedentaryOverlapMinutes: nil,
                heartRateRangeBPM: nil,
                averageHeartRateBPM: nil,
                sedentaryBaselineBPM: nil
            )
        }

        let interval = DateInterval(start: event.timestamp, end: endedAt)
        let meetingHeartRates = state.heartRateSeries.filter {
            interval.contains($0.observedAt)
        }
        let meetingValues = meetingHeartRates.map(\.beatsPerMinute)
        let roundedValues = meetingValues.map { Int($0.rounded()) }
        let heartRateRange = roundedValues.min().flatMap { lowest in
            roundedValues.max().map { lowest...$0 }
        }
        let averageHeartRate = meetingValues.isEmpty
            ? nil
            : Int((meetingValues.reduce(0, +) / Double(meetingValues.count)).rounded())
        let sedentaryOverlapSeconds = state.sedentaryPeriods.reduce(0.0) {
            partial, period in
            partial + overlap(
                interval,
                DateInterval(start: period.startedAt, end: period.endedAt)
            )
        }
        let sedentaryOverlapMinutes = state.sedentaryPeriods.isEmpty
            ? nil
            : Int((sedentaryOverlapSeconds / 60).rounded())
        let baselineValues = state.heartRateSeries
            .filter { !interval.contains($0.observedAt) }
            .filter { sample in
                state.sedentaryPeriods.contains {
                    $0.startedAt <= sample.observedAt && sample.observedAt < $0.endedAt
                }
            }
            .map(\.beatsPerMinute)
        let baseline = baselineValues.count >= 3
            ? RobustBaseline(values: baselineValues).map { Int($0.center.rounded()) }
            : nil

        return TimelineEventDetail(
            mealRecord: nil,
            attendeeNames: event.attendeeNames,
            durationMinutes: Int((interval.duration / 60).rounded()),
            sedentaryOverlapMinutes: sedentaryOverlapMinutes,
            heartRateRangeBPM: heartRateRange,
            averageHeartRateBPM: averageHeartRate,
            sedentaryBaselineBPM: baseline
        )
    }

    private static func overlap(_ lhs: DateInterval, _ rhs: DateInterval) -> TimeInterval {
        max(0, min(lhs.end, rhs.end).timeIntervalSince(max(lhs.start, rhs.start)))
    }
}

public enum TimelineExperienceGenerator {
    private static let duplicateTolerance: TimeInterval = 10 * 60

    /// The timeline is a day narrative, not the full interval list — the home
    /// card and its detail view still show every segment. Below an hour,
    /// stillness rows would bury the meals and workouts around them.
    static let sedentaryTimelineMinimumMinutes = 60

    /// Half an hour is the least that still reads as "I sat there" once sleep
    /// has been cut out of the stretch.
    static let sedentaryFragmentMinimumMinutes = 30

    public static func make(
        state: AsterState,
        trainingLoads: [TrainingLoadSample],
        calendarEvents: [CalendarTimelineEvent] = [],
        day: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> [TimelineExperience] {
        var experiences = state.timeline
            .filter { calendar.isDate($0.timestamp, inSameDayAs: day) }
            .map(TimelineExperience.init(stored:))

        appendSleepExperiences(
            from: state.healthDetails.sleep,
            day: day,
            calendar: calendar,
            into: &experiences
        )
        appendNapExperiences(
            state.sleepNaps,
            day: day,
            calendar: calendar,
            into: &experiences
        )
        appendLocalWorkouts(
            state.workouts,
            day: day,
            calendar: calendar,
            into: &experiences
        )
        appendImportedWorkouts(
            trainingLoads,
            day: day,
            calendar: calendar,
            into: &experiences
        )
        appendCalendarExperiences(
            calendarEvents,
            day: day,
            calendar: calendar,
            into: &experiences
        )
        appendMoodExperiences(
            state.moodCheckIns,
            day: day,
            calendar: calendar,
            into: &experiences
        )
        // Last, so a stillness stretch never displaces a workout or meeting
        // it happens to sit against.
        appendSedentaryExperiences(
            synced: state.sedentaryPeriods,
            asleep: asleepIntervals(in: state),
            day: day,
            calendar: calendar,
            into: &experiences
        )

        return experiences.sorted {
            if $0.timestamp == $1.timestamp {
                return $0.id < $1.id
            }
            return $0.timestamp < $1.timestamp
        }
    }

    private static func appendSleepExperiences(
        from sleep: SleepDetailSnapshot,
        day: Date,
        calendar: Calendar,
        into experiences: inout [TimelineExperience]
    ) {
        let source = cleanSource(sleep.source)
        guard source != nil, !sleep.isPartial else {
            return
        }

        if let wakeTime = sleep.wakeTime,
           calendar.isDate(wakeTime, inSameDayAs: day)
        {
            let sleepDuration = durationLabel(minutes: sleep.asleepMinutes)
            experiences.append(
                TimelineExperience(
                    id: "sleep:wake:\(wakeTime.timeIntervalSince1970)",
                    timestamp: wakeTime,
                    kind: .movement,
                    semantic: .sleep,
                    title: L("timeline.event.wake"),
                    subtitle: sleepDuration.isEmpty
                        ? L("timeline.event.sleepEnded")
                        : L("timeline.event.lastNightSleep", sleepDuration),
                    source: source,
                    isAutomatic: true
                )
            )
        }

        if let bedtime = sleep.bedtime,
           calendar.isDate(bedtime, inSameDayAs: day)
        {
            experiences.append(
                TimelineExperience(
                    id: "sleep:bedtime:\(bedtime.timeIntervalSince1970)",
                    timestamp: bedtime,
                    kind: .movement,
                    semantic: .sleep,
                    title: L("timeline.event.sleepStart"),
                    subtitle: L("timeline.event.sleepStarted"),
                    source: source,
                    isAutomatic: true
                )
            )
        }
    }

    /// Daytime naps are their own row. The main-sleep rows only cover the
    /// night, so without this an afternoon nap vanishes from the day it
    /// actually happened on.
    private static func appendNapExperiences(
        _ naps: [SleepNapSession],
        day: Date,
        calendar: Calendar,
        into experiences: inout [TimelineExperience]
    ) {
        for nap in naps where
            nap.durationMinutes > 0 &&
            nap.endedAt > nap.startedAt &&
            calendar.isDate(nap.startedAt, inSameDayAs: day)
        {
            experiences.append(
                TimelineExperience(
                    id: "nap:\(nap.id)",
                    timestamp: nap.startedAt,
                    kind: .movement,
                    semantic: .sleep,
                    title: L("timeline.event.nap"),
                    subtitle: L("timeline.event.duration", durationLabel(minutes: nap.durationMinutes)),
                    source: cleanSource(nap.source),
                    isAutomatic: nap.origin == .device
                )
            )
        }
    }

    /// Stillness stretches as the wearable synced them.
    private static func appendSedentaryExperiences(
        synced: [SedentaryPeriod],
        asleep: [DateInterval],
        day: Date,
        calendar: Calendar,
        into experiences: inout [TimelineExperience]
    ) {
        let syncedForDay = synced.flatMap {
            presentableFragments($0, on: day, asleep: asleep, calendar: calendar)
        }
        // 「静止」not「久坐」: the source measures a body that did not move,
        // and standing still counts. See the home card's own wording.
        for period in syncedForDay where
            !hasMovement(overlapping: period.startedAt...period.endedAt, in: experiences)
        {
            experiences.append(
                sedentaryExperience(
                    period,
                    idPrefix: "sedentary",
                    title: L("timeline.event.stillness"),
                    fallbackSource: L("timeline.source.googleFitbit"),
                    calendar: calendar
                )
            )
        }
    }

    /// Sleep is not stillness worth a row. HealthKit's own sleep samples are
    /// already excluded upstream, but a nap logged by hand — or a night that
    /// only Fitbit recorded — never reaches that filter.
    private static func asleepIntervals(in state: AsterState) -> [DateInterval] {
        var intervals = state.sleepNaps
            .filter { $0.endedAt > $0.startedAt }
            .map { DateInterval(start: $0.startedAt, end: $0.endedAt) }
        let sleep = state.healthDetails.sleep
        if sleep.isPartial {
            return intervals + sleep.segments.map { DateInterval(start: $0.start, end: $0.end) }
        }
        if let wakeTime = sleep.wakeTime {
            // Fitbit often reports a wake time and a duration but no bedtime,
            // and a window that only exists half the time is a guard that
            // silently does nothing.
            let bedtime = sleep.bedtime
                ?? wakeTime.addingTimeInterval(-Double(sleep.asleepMinutes) * 60)
            if wakeTime > bedtime {
                intervals.append(DateInterval(start: bedtime, end: wakeTime))
            }
        }
        return intervals
    }

    /// What is left of a stretch once sleep is cut out of it. The row's own
    /// subtitle prints the range, so it must not claim minutes the user spent
    /// asleep — a stretch that ran from before waking starts at the wake time.
    ///
    /// Two thresholds, because they answer different questions: the raw
    /// stretch decides whether this is a story worth a row at all, and the
    /// remaining fragment decides whether there is still enough of it left to
    /// tell.
    private static func presentableFragments(
        _ period: SedentaryPeriod,
        on day: Date,
        asleep: [DateInterval],
        calendar: Calendar
    ) -> [SedentaryPeriod] {
        guard period.endedAt > period.startedAt,
              period.durationMinutes >= sedentaryTimelineMinimumMinutes
        else {
            return []
        }
        let whole = DateInterval(start: period.startedAt, end: period.endedAt)
        return subtract(asleep, from: whole)
            .compactMap { fragment in
                let minutes = Int((fragment.duration / 60).rounded())
                guard minutes >= sedentaryFragmentMinimumMinutes,
                      calendar.isDate(fragment.start, inSameDayAs: day)
                else {
                    return nil
                }
                guard fragment.start != period.startedAt
                    || fragment.end != period.endedAt
                else {
                    return period
                }
                return SedentaryPeriod(
                    id: "\(period.id):\(Int(fragment.start.timeIntervalSince1970))",
                    startedAt: fragment.start,
                    endedAt: fragment.end,
                    durationMinutes: minutes,
                    source: period.source
                )
            }
    }

    /// Cutting rather than dropping: waking at 07:00 inside a still stretch
    /// that started at 02:00 should still leave the morning visible.
    private static func subtract(
        _ excluded: [DateInterval],
        from run: DateInterval
    ) -> [DateInterval] {
        var fragments = [run]
        for interval in excluded.sorted(by: { $0.start < $1.start }) {
            var remaining: [DateInterval] = []
            for fragment in fragments {
                guard fragment.intersects(interval) else {
                    remaining.append(fragment)
                    continue
                }
                if interval.start > fragment.start {
                    remaining.append(
                        DateInterval(start: fragment.start, end: interval.start)
                    )
                }
                if interval.end < fragment.end {
                    remaining.append(
                        DateInterval(start: interval.end, end: fragment.end)
                    )
                }
            }
            fragments = remaining
        }
        return fragments
    }

    private static func sedentaryExperience(
        _ period: SedentaryPeriod,
        idPrefix: String,
        title: String,
        fallbackSource: String,
        calendar: Calendar
    ) -> TimelineExperience {
        let formatter = clockFormatter(calendar: calendar)
        return TimelineExperience(
            id: "\(idPrefix):\(period.id)",
            timestamp: period.startedAt,
            kind: .movement,
            semantic: .sedentary,
            title: title,
            subtitle: "\(formatter.string(from: period.startedAt))–\(formatter.string(from: period.endedAt))",
            trailing: durationLabel(minutes: period.durationMinutes),
            source: cleanSource(period.source) ?? fallbackSource,
            isAutomatic: true
        )
    }

    private static func appendLocalWorkouts(
        _ workouts: [RecordedWorkout],
        day: Date,
        calendar: Calendar,
        into experiences: inout [TimelineExperience]
    ) {
        for workout in workouts where
            calendar.isDate(workout.startedAt, inSameDayAs: day) &&
            !hasMovement(overlapping: workout.startedAt...workout.endedAt, in: experiences)
        {
            let duration = max(1, Int((workout.activeDuration / 60).rounded()))
            let distance = workout.distanceMeters >= 100
                ? L("timeline.event.distance", String(format: "%.2f", workout.distanceMeters / 1_000))
                : nil
            experiences.append(
                TimelineExperience(
                    id: "local-workout:\(workout.id.uuidString.lowercased())",
                    timestamp: workout.startedAt,
                    kind: .movement,
                    title: workout.activity.displayName,
                    subtitle: [L("timeline.event.durationMinutes", "\(duration)"), distance]
                        .compactMap { $0 }
                        .joined(separator: " · "),
                    trailing: workout.averageHeartRateBPM.map { "\($0) bpm" },
                    source: L("timeline.source.local"),
                    isAutomatic: true
                )
            )
        }
    }

    private static func appendImportedWorkouts(
        _ trainingLoads: [TrainingLoadSample],
        day: Date,
        calendar: Calendar,
        into experiences: inout [TimelineExperience]
    ) {
        for load in trainingLoads where
            load.durationMinutes > 0 &&
            calendar.isDate(load.startedAt, inSameDayAs: day) &&
            !hasMovement(overlapping: load.startedAt...load.endedAt, in: experiences)
        {
            experiences.append(
                TimelineExperience(
                    id: "training-load:\(load.id)",
                    timestamp: load.startedAt,
                    kind: .movement,
                    title: L("timeline.event.workout"),
                    subtitle: L("timeline.event.durationMinutes", "\(load.durationMinutes)"),
                    trailing: load.effortScore.map {
                        L("timeline.event.effort", "\(Int($0.rounded()))")
                    },
                    source: cleanSource(load.source),
                    isAutomatic: true
                )
            )
        }
    }

    private static func appendCalendarExperiences(
        _ events: [CalendarTimelineEvent],
        day: Date,
        calendar: Calendar,
        into experiences: inout [TimelineExperience]
    ) {
        let formatter = clockFormatter(calendar: calendar)

        for event in events where
            calendar.isDate(event.startedAt, inSameDayAs: day) &&
            event.endedAt > event.startedAt &&
            !hasCalendarEntry(near: event.startedAt, in: experiences)
        {
            experiences.append(
                TimelineExperience(
                    id: "calendar:\(event.id)",
                    timestamp: event.startedAt,
                    endedAt: event.endedAt,
                    kind: .calendar,
                    title: event.title,
                    subtitle: "\(formatter.string(from: event.startedAt))–\(formatter.string(from: event.endedAt))",
                    source: L("timeline.source.calendar"),
                    isAutomatic: true,
                    attendeeNames: event.attendeeNames
                )
            )
        }
    }

    /// Every mood the user recorded that day, each on its own row. No
    /// de-duplication against anything else: a feeling logged at 15:00 is
    /// evidence in its own right even if a meeting was running at the time.
    private static func appendMoodExperiences(
        _ checkIns: [MoodCheckIn],
        day: Date,
        calendar: Calendar,
        into experiences: inout [TimelineExperience]
    ) {
        for checkIn in checkIns where
            calendar.isDate(checkIn.recordedAt, inSameDayAs: day)
        {
            experiences.append(
                TimelineExperience(
                    id: "mood:\(checkIn.id.uuidString.lowercased())",
                    timestamp: checkIn.recordedAt,
                    kind: .calendar,
                    semantic: .mood,
                    title: checkIn.valence.title,
                    subtitle: checkIn.timelineSubtitle,
                    isAutomatic: false,
                    moodCheckInID: checkIn.id
                )
            )
        }
    }

    /// A manually logged meeting close to the calendar entry wins; two rows
    /// for the same meeting read as a bug.
    private static func hasCalendarEntry(
        near timestamp: Date,
        in experiences: [TimelineExperience]
    ) -> Bool {
        experiences.contains {
            $0.semantic == .calendar &&
                abs($0.timestamp.timeIntervalSince(timestamp)) <= duplicateTolerance
        }
    }

    private static func hasMovement(
        overlapping interval: ClosedRange<Date>,
        in experiences: [TimelineExperience]
    ) -> Bool {
        let lowerBound = interval.lowerBound.addingTimeInterval(-duplicateTolerance)
        let upperBound = interval.upperBound.addingTimeInterval(duplicateTolerance)
        return experiences.contains {
            $0.semantic == .movement &&
                $0.timestamp >= lowerBound &&
                $0.timestamp <= upperBound
        }
    }

    private static func clockFormatter(calendar: Calendar) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter
    }

    private static func cleanSource(_ source: String) -> String? {
        let clean = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty,
              clean != L("timeline.source.unauthorized"),
              clean != L("timeline.source.noData")
        else {
            return nil
        }
        return clean
    }

    private static func durationLabel(minutes: Int) -> String {
        guard minutes > 0 else {
            return ""
        }
        let hours = minutes / 60
        let remainingMinutes = minutes % 60
        if hours == 0 {
            return L("timeline.duration.minutes", "\(remainingMinutes)")
        }
        if remainingMinutes == 0 {
            return L("timeline.duration.hours", "\(hours)")
        }
        return L("timeline.duration.hoursMinutes", "\(hours)", "\(remainingMinutes)")
    }
}
