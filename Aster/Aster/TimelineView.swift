import Charts
import SwiftUI

/// The timeline groups high-value records into day bands. Empty bands stay
/// hidden so the screen never turns normal life into a manual logging chore.
struct DaySegment: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let startMinute: Int
    let endMinute: Int

    static let all: [DaySegment] = [
        DaySegment(id: "early", title: L("timeline.segment.early"), symbol: "moon.stars.fill", startMinute: 0, endMinute: 6 * 60),
        DaySegment(id: "morning", title: L("timeline.segment.morning"), symbol: "sun.max.fill", startMinute: 6 * 60, endMinute: 11 * 60 + 30),
        DaySegment(id: "noon", title: L("timeline.segment.noon"), symbol: "fork.knife", startMinute: 11 * 60 + 30, endMinute: 14 * 60),
        DaySegment(id: "afternoon", title: L("timeline.segment.afternoon"), symbol: "cloud.sun.fill", startMinute: 14 * 60, endMinute: 18 * 60),
        DaySegment(id: "evening", title: L("timeline.segment.evening"), symbol: "moon.fill", startMinute: 18 * 60, endMinute: 24 * 60),
    ]

    var rangeLabel: String {
        "\(Self.clockLabel(startMinute))-\(Self.clockLabel(endMinute - 1))"
    }

    func contains(minuteOfDay: Int) -> Bool {
        minuteOfDay >= startMinute && minuteOfDay < endMinute
    }

    private static func clockLabel(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }
}

struct TimelineView: View {
    @EnvironmentObject private var store: AppStore
    @State private var selectedDate = Date()
    @State private var pendingDeletion: TimelineEvent?
    /// 心情不存在 `state.timeline` 里，走不了上面那条删除路径，
    /// 但它同样是用户手记的——点错一次就不该永久留着。
    @State private var pendingMoodDeletion: MoodCheckIn?
    @State private var showManualEvent = false
    @State private var showMoodCheckIn = false
    @State private var showMealCapture = false
    @State private var selectedEvent: TimelineExperience?

    private var calendar: Calendar {
        .autoupdatingCurrent
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(dateSubtitle)
                            .font(.caption)
                            .foregroundStyle(Color.pulseMuted)
                        Text(calendar.isDateInToday(selectedDate) ? L("timeline.title.today") : L("timeline.title.default"))
                            .font(.title.bold())
                            .foregroundStyle(Color.pulseInk)
                    }
                    Spacer()
                    Button {
                        showMealCapture = true
                    } label: {
                        Image(systemName: "camera.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.pulseMintDark)
                            .frame(width: 38, height: 38)
                            .background(Color.pulseMintSoft, in: Circle())
                    }
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel(L("timeline.capture.label"))
                    .accessibilityHint(L("timeline.capture.hint"))
                    Button {
                        showManualEvent = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.pulseBlueDark)
                            .frame(width: 38, height: 38)
                            .background(Color.pulseBlueSoft, in: Circle())
                    }
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel(L("timeline.addManual.label"))
                    .accessibilityHint(L("timeline.addManual.hint"))
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 14) {
                    Button {
                        moveDay(-1)
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .accessibilityLabel(L("timeline.day.previous"))

                    DatePicker(
                        L("timeline.datePicker.label"),
                        selection: $selectedDate,
                        in: ...Date(),
                        displayedComponents: .date
                    )
                    .labelsHidden()
                    .datePickerStyle(.compact)
                    .frame(maxWidth: .infinity)

                    Button {
                        moveDay(1)
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .disabled(calendar.isDateInToday(selectedDate))
                    .accessibilityLabel(L("timeline.day.next"))
                }
                .font(.headline)
                .foregroundStyle(Color.pulseMintDark)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 15))
                .overlay { RoundedRectangle(cornerRadius: 15).stroke(Color.pulseLine) }

                HStack(spacing: 0) {
                    // 全 App 统一叫「记录」（运动记录、饮食记录、删除记录），
                    // 不再引入「经历」这个只在时间线出现的词。
                    SummaryMetric(value: "\(selectedTimeline.count)", label: L("timeline.summary.records"))
                    Divider().frame(height: 32)
                    SummaryMetric(
                        value: "\(selectedTimeline.filter { $0.semantic == .meal }.count)",
                        label: L("timeline.summary.meals")
                    )
                    Divider().frame(height: 32)
                    SummaryMetric(
                        value: "\(selectedTimeline.filter { $0.semantic == .calendar }.count)",
                        label: L("timeline.summary.events")
                    )
                    Divider().frame(height: 32)
                    SummaryMetric(
                        value: "\(selectedTimeline.filter { $0.semantic == .movement }.count)",
                        label: L("timeline.summary.activity")
                    )
                }
                .padding(.vertical, 13)
                .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 15))
                .overlay { RoundedRectangle(cornerRadius: 15).stroke(Color.pulseLine) }

                if selectedTimeline.isEmpty {
                    HistoryEmptyState(
                        title: calendar.isDateInToday(selectedDate)
                            ? L("timeline.empty.today")
                            : L("timeline.empty.otherDay"),
                        // 已连接却说「连接后会出现」是在骗人——首页明明有当日
                        // 数据。连接态改说真话：时段还没形成。
                        detail: store.state.hasRealHealthData
                            ? L("timeline.empty.detailConnected")
                            : L("timeline.empty.detail"),
                        symbol: "clock"
                    )
                    .historyCard()
                } else {
                    ForEach(visibleSegments) { segment in
                        segmentSection(segment)
                    }
                }

                Label(L("timeline.autoNote"), systemImage: "sparkles")
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 18)
            .padding(.top, 18)
            // The root tab bar adds its own safe-area inset.
            .padding(.bottom, 24)
        }
        .background(Color.pulseSoft)
        .navigationBarHidden(true)
        .navigationDestination(isPresented: $showMealCapture) {
            MealLogView(launchMode: .capture)
        }
        .sheet(isPresented: $showManualEvent) {
            ManualEventSheet(
                defaultDate: calendar.isDateInToday(selectedDate)
                    ? Date()
                    : selectedDate,
                onCaptureMeal: {
                    showMealCapture = true
                },
                onRecordMood: {
                    showMoodCheckIn = true
                }
            )
            .environmentObject(store)
        }
        .confirmationDialog(
            L("timeline.delete.confirmTitle", pendingDeletion?.title ?? ""),
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(L("timeline.delete.action"), role: .destructive) {
                if let event = pendingDeletion {
                    store.removeTimelineEvent(event.id)
                }
                pendingDeletion = nil
            }
            Button(L("timeline.common.cancel"), role: .cancel) {
                pendingDeletion = nil
            }
        } message: {
            Text(
                pendingDeletion?.kind == .meal
                    ? L("timeline.delete.mealMessage")
                    : L("timeline.delete.irreversible")
            )
        }
        .confirmationDialog(
            L("timeline.deleteMood.confirmTitle", pendingMoodDeletion?.valence.title ?? ""),
            isPresented: Binding(
                get: { pendingMoodDeletion != nil },
                set: { if !$0 { pendingMoodDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(L("timeline.delete.action"), role: .destructive) {
                if let checkIn = pendingMoodDeletion {
                    store.removeMoodCheckIn(checkIn.id)
                }
                pendingMoodDeletion = nil
            }
            Button(L("timeline.common.cancel"), role: .cancel) {
                pendingMoodDeletion = nil
            }
        } message: {
            Text(L("timeline.delete.irreversible"))
        }
        .sheet(isPresented: $showMoodCheckIn) {
            MoodCheckInSheet(
                recordedAt: calendar.isDateInToday(selectedDate)
                    ? Date()
                    : selectedDate
            )
            .environmentObject(store)
        }
        .sheet(item: $selectedEvent) { event in
            TimelineEventDetailSheet(event: event, state: store.state)
        }
    }

    private var selectedTimeline: [TimelineExperience] {
        TimelineExperienceGenerator.make(
            state: store.state,
            trainingLoads: store.appleTrainingLoads,
            calendarEvents: store.calendarTimelineEvents,
            day: selectedDate,
            calendar: calendar
        )
    }

    // MARK: - 时段分组

    private var visibleSegments: [DaySegment] {
        DaySegment.all.filter { !events(in: $0).isEmpty }
    }

    private func events(in segment: DaySegment) -> [TimelineExperience] {
        selectedTimeline
            .filter { event in
                let components = calendar.dateComponents(
                    [.hour, .minute],
                    from: event.timestamp
                )
                let minute = (components.hour ?? 0) * 60 + (components.minute ?? 0)
                return segment.contains(minuteOfDay: minute)
            }
            .sorted { $0.timestamp < $1.timestamp }
    }

    @ViewBuilder
    private func segmentSection(_ segment: DaySegment) -> some View {
        let segmentEvents = events(in: segment)
        VStack(spacing: 8) {
            HStack(spacing: 7) {
                Label(segment.title, systemImage: segment.symbol)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.pulseBlueDark)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.pulseBlueSoft, in: Capsule())
                Text(segment.rangeLabel)
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
                Spacer()
                Text(
                    L(
                        segmentEvents.count == 1
                            ? "timeline.segment.count.one"
                            : "timeline.segment.count.many",
                        "\(segmentEvents.count)"
                    )
                )
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
            }

            VStack(spacing: 0) {
                ForEach(segmentEvents) { event in
                    Button {
                        selectedEvent = event
                    } label: {
                        HStack(spacing: 4) {
                            TimelineEventRow(event: event)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.pulseMuted)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(L("timeline.detail.openHint"))
                    .contextMenu {
                            if let storedEventID = event.storedEventID,
                               let storedEvent = store.state.timeline.first(
                                where: { $0.id == storedEventID }
                               )
                            {
                                Button(role: .destructive) {
                                    pendingDeletion = storedEvent
                                } label: {
                                    Label(L("timeline.context.deleteRecord"), systemImage: "trash")
                                }
                            }
                            if let moodID = event.moodCheckInID,
                               let checkIn = store.state.moodCheckIns.first(
                                where: { $0.id == moodID }
                               )
                            {
                                Button(role: .destructive) {
                                    pendingMoodDeletion = checkIn
                                } label: {
                                    Label(L("timeline.context.deleteMood"), systemImage: "trash")
                                }
                            }
                        }
                }
            }
            .historyCard()
        }
    }

    private var dateSubtitle: String {
        selectedDate.formatted(
            Date.FormatStyle()
                .locale(LocalizationStore.shared.locale)
                .month(.wide)
                .day()
                .weekday(.wide)
        )
    }

    private func moveDay(_ offset: Int) {
        guard let date = calendar.date(byAdding: .day, value: offset, to: selectedDate) else {
            return
        }
        if date <= Date() || calendar.isDateInToday(date) {
            selectedDate = date
        }
    }
}

private struct TimelineEventDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    let event: TimelineExperience
    let state: AsterState

    private var detail: TimelineEventDetail {
        TimelineEventDetail.make(event: event, state: state)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(event.title)
                            .font(.title2.bold())
                            .foregroundStyle(Color.pulseInk)
                        Label(timeLabel, systemImage: "clock")
                        if let source = event.source {
                            Label(source, systemImage: "link")
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(Color.pulseMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .historyCard()

                    if event.semantic == .meal {
                        mealSection
                    } else if event.semantic == .calendar {
                        meetingSection
                    } else {
                        DetailSection(title: L("timeline.detail.record")) {
                            DetailLine(title: L("timeline.detail.content"), value: event.subtitle)
                            if let trailing = event.trailing {
                                DetailLine(title: L("timeline.detail.value"), value: trailing)
                            }
                        }
                    }
                }
                .padding(20)
            }
            .background(Color.pulseSoft)
            .navigationTitle(L("timeline.detail.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("timeline.detail.done")) { dismiss() }
                }
            }
        }
    }

    private var mealSection: some View {
        DetailSection(title: L("timeline.detail.meal")) {
            DetailLine(title: L("timeline.detail.foods"), value: event.subtitle)
            if let meal = detail.mealRecord {
                DetailLine(
                    title: L("timeline.detail.calories"),
                    value: L("timeline.detail.kcal", "\(meal.calories)")
                )
                if let protein = meal.proteinGrams,
                   let carbohydrate = meal.carbohydrateGrams,
                   let fat = meal.fatGrams {
                    DetailLine(
                        title: L("timeline.detail.macros"),
                        value: L(
                            "timeline.detail.macrosValue",
                            "\(Int(protein.rounded()))",
                            "\(Int(carbohydrate.rounded()))",
                            "\(Int(fat.rounded()))"
                        )
                    )
                }
            } else if let trailing = event.trailing {
                DetailLine(title: L("timeline.detail.calories"), value: trailing)
            }
        }
    }

    private var meetingSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            DetailSection(title: L("timeline.detail.meeting")) {
                DetailLine(
                    title: L("timeline.detail.attendees"),
                    value: detail.attendeeNames.isEmpty
                        ? L("timeline.detail.attendeesMissing")
                        : detail.attendeeNames.joined(separator: L("timeline.detail.listSeparator"))
                )
                if let duration = detail.durationMinutes {
                    DetailLine(
                        title: L("timeline.detail.duration"),
                        value: L("timeline.detail.minutes", "\(duration)")
                    )
                }
            }

            DetailSection(title: L("timeline.detail.bodyContext")) {
                if let stillness = detail.sedentaryOverlapMinutes {
                    DetailLine(
                        title: L("timeline.detail.stillness"),
                        value: L("timeline.detail.minutes", "\(stillness)")
                    )
                } else {
                    Text(L("timeline.detail.stillnessMissing"))
                        .foregroundStyle(Color.pulseMuted)
                }
                if let range = detail.heartRateRangeBPM,
                   let average = detail.averageHeartRateBPM {
                    DetailLine(
                        title: L("timeline.detail.heartRate"),
                        value: L(
                            "timeline.detail.heartRateValue",
                            "\(range.lowerBound)",
                            "\(range.upperBound)",
                            "\(average)"
                        )
                    )
                } else {
                    Text(L("timeline.detail.heartRateMissing"))
                        .foregroundStyle(Color.pulseMuted)
                }
                if let baseline = detail.sedentaryBaselineBPM {
                    DetailLine(
                        title: L("timeline.detail.staticBaseline"),
                        value: L("timeline.detail.bpm", "\(baseline)")
                    )
                }
                Text(L("timeline.detail.associationCaveat"))
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
            }
        }
    }

    private var timeLabel: String {
        let start = event.timestamp.pulseFormatted(date: .abbreviated, time: .shortened)
        guard let endedAt = event.endedAt else { return start }
        return "\(start)–\(endedAt.pulseFormatted(date: .omitted, time: .shortened))"
    }
}

private struct DetailSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline).foregroundStyle(Color.pulseInk)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .historyCard()
    }
}

private struct DetailLine: View {
    let title: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).foregroundStyle(Color.pulseMuted)
            Spacer()
            Text(value)
                .foregroundStyle(Color.pulseInk)
                .multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }
}

enum HistoryWindow: Int, CaseIterable, Identifiable {
    case sevenDays
    case thirtyDays
    case all

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .sevenDays: L("timeline.window.sevenDays")
        case .thirtyDays: L("timeline.window.thirtyDays")
        case .all: L("timeline.window.all")
        }
    }

    func contains(
        _ date: Date,
        now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> Bool {
        guard self != .all else { return true }
        let dayCount = self == .sevenDays ? 7 : 30
        let today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -(dayCount - 1), to: today)
            ?? .distantPast
        return date >= start && date < calendar.date(byAdding: .day, value: 1, to: today)!
    }
}

struct HistoryWindowPicker: View {
    @Binding var selection: HistoryWindow

    var body: some View {
        Picker(L("timeline.window.picker"), selection: $selection) {
            ForEach(HistoryWindow.allCases) { item in
                Text(item.title).tag(item)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("history-window-picker")
    }
}

struct HealthMetricHistoryView: View {
    @EnvironmentObject private var store: AppStore
    @State private var window: HistoryWindow
    @State private var metric: HistoricalHealthMetric = .recovery

    init(
        initialWindow: HistoryWindow = .thirtyDays,
        initialMetric: MetricKind? = nil
    ) {
        _window = State(initialValue: initialWindow)
        _metric = State(
            initialValue: initialMetric.map(HistoricalHealthMetric.init) ?? .recovery
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HistoryWindowPicker(selection: $window)
                HStack(spacing: 4) {
                    Picker(L("timeline.metric.picker"), selection: $metric) {
                        ForEach(HistoricalHealthMetric.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .pickerStyle(.menu)
                    // 曲线只说数字怎么变，不说这个数字是谁测的、怎么测的。
                    if let topic = metric.topic {
                        MetricInfoButton(topic: topic)
                    }
                    Spacer(minLength: 0)
                }

                MetricTrendSection(metric: metric, records: records)

                // 曲线只说数字怎么变。这一段说这个数是什么、以及想让它好转
                // 能做什么——原来这两件事都藏在标题旁边那个问号后面，
                // 看完曲线的人不会顺手去点它。没写释义的指标不放这段。
                if let topic = metric.topic {
                    MetricPrimerSection(topic: topic)
                }

                if !chartPoints.isEmpty {
                    dailyRecordList
                }
                HistoricalDataFootnote()
            }
            .padding(20)
        }
        .background(Color.pulseSoft)
        .navigationTitle(L("timeline.metricStats.title", metric.title))
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(false)
        .toolbar(.visible, for: .navigationBar)
        .hidesRootTabBar()
    }

    private var dailyRecordList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("timeline.dailyRecords.title")).font(.headline)
            ForEach(records.reversed()) { record in
                HStack {
                    Text(record.date.pulseFormatted(date: .abbreviated, time: .omitted))
                    Spacer()
                    Text(metric.label(for: record) ?? "—")
                        .foregroundStyle(Color.pulseInk)
                    Text(record.sources.joined(separator: " + "))
                        .font(.caption2)
                        .foregroundStyle(Color.pulseMuted)
                }
                .font(.subheadline)
                if record.id != records.first?.id {
                    Divider()
                }
            }
        }
        .historyCard()
    }

    private var records: [DailyHealthRecord] {
        store.state.healthHistory.filter { window.contains($0.date) }
    }

    private var chartPoints: [HealthChartPoint] {
        records.compactMap { record in
            metric.value(for: record).map {
                HealthChartPoint(date: record.date, value: $0)
            }
        }
    }

}

/// 一条指标的趋势曲线，连同它的空态与「只有一天、还画不出趋势」态。
///
/// 统计页和各详情页共用这一份渲染：睡眠曲线在两个地方长得一样、坐标轴口径
/// 一致，才不会让人以为看到的是两组不同的数据。
struct MetricTrendSection: View {
    let metric: HistoricalHealthMetric
    let records: [DailyHealthRecord]

    private var chartPoints: [HealthChartPoint] {
        records.compactMap { record in
            metric.value(for: record).map {
                HealthChartPoint(date: record.date, value: $0)
            }
        }
    }

    /// 个人常规范围：近 `RecoveryBaseline.windowDays` 天稳健中位数 ±10%，与「你这个数怎么样」同一个
    /// 门槛与同一套口径过滤（HRV 跨口径不进基线）。睡眠的存储单位是分钟，
    /// 图上画的是小时，带子跟着换算。攒不够天数就没有带子，不画假区间。
    private var personalBand: MetricExplainer.PersonalBand? {
        guard let topic = metric.topic else {
            // 没进释义体系的指标（呼吸率、夜间最低心率、VO2max）：
            // 同一种带子，数值序列按本枚举自己的口径抽。
            return MetricExplainer.personalBand(
                previousValues: records.dropLast().compactMap { metric.value(for: $0) }
            )
        }
        guard let band = MetricExplainer.personalBand(
            for: topic,
            history: records
        ) else { return nil }
        guard metric == .sleep else { return band }
        return MetricExplainer.PersonalBand(
            range: (band.range.lowerBound / 60)...(band.range.upperBound / 60),
            baselineDays: band.baselineDays
        )
    }

    /// Fit the axis to the data instead of always anchoring at zero: sleep
    /// varies between 6–8 h, and a 0-based axis flattens that variation into
    /// a near-straight line. 10% padding keeps points off the chart edges.
    /// 有个人常规范围时，轴同时容下带子——带边贴着图边会像被裁掉。
    private var chartYDomain: ClosedRange<Double> {
        var values = chartPoints.map(\.value)
        if let band = personalBand {
            values.append(contentsOf: [band.range.lowerBound, band.range.upperBound])
        }
        guard let min = values.min(), let max = values.max() else {
            return 0...1
        }
        let padding = Swift.max((max - min) * 0.1, Swift.max(max, 1) * 0.02)
        return (min - padding)...(max + padding)
    }

    private var latestValue: String {
        records.reversed().compactMap { metric.label(for: $0) }.first ?? "—"
    }

    var body: some View {
        if chartPoints.isEmpty {
            HistoryEmptyState(
                title: L("timeline.trend.emptyTitle", metric.title),
                detail: L("timeline.trend.emptyDetail"),
                symbol: metric.symbol
            )
            .historyCard()
        } else if chartPoints.count < 2 {
            // One point is not a trend; a lone dot on an axis reads as
            // a broken chart. Show the reading and say what's missing.
            VStack(alignment: .leading, spacing: 10) {
                header
                Label(
                    L("timeline.trend.singlePoint", metric.title),
                    systemImage: "chart.line.uptrend.xyaxis"
                )
                .font(.subheadline)
                .foregroundStyle(Color.pulseMuted)
                .fixedSize(horizontal: false, vertical: true)
            }
            .historyCard()
        } else {
            VStack(alignment: .leading, spacing: 14) {
                header
                Chart {
                    // 带子画在数据系列底下：它是背景语境，不是又一条数据。
                    if let band = personalBand {
                        RectangleMark(
                            yStart: .value(L("timeline.chart.bandAxis"), band.range.lowerBound),
                            yEnd: .value(L("timeline.chart.bandAxis"), band.range.upperBound)
                        )
                        .foregroundStyle(metric.chartColor.opacity(0.14))
                    }
                    ForEach(chartPoints) { point in
                        LineMark(
                            x: .value(L("timeline.chart.dateAxis"), point.date),
                            y: .value(metric.title, point.value)
                        )
                        .foregroundStyle(metric.chartColor)
                        .interpolationMethod(.catmullRom)
                        PointMark(
                            x: .value(L("timeline.chart.dateAxis"), point.date),
                            y: .value(metric.title, point.value)
                        )
                        .foregroundStyle(metric.chartColor)
                    }
                }
                .frame(height: 240)
                .chartYScale(domain: chartYDomain)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) {
                        AxisGridLine().foregroundStyle(Color.pulseLine)
                        AxisValueLabel(format: .dateTime.month().day())
                    }
                }
                .chartYAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { value in
                        AxisGridLine().foregroundStyle(Color.pulseLine)
                        if let raw = value.as(Double.self) {
                            AxisValueLabel {
                                Text(metric.axisLabel(for: raw))
                            }
                        }
                    }
                }

                if let band = personalBand {
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(metric.chartColor.opacity(0.14))
                            .frame(width: 14, height: 10)
                        Text(L("timeline.chart.bandLegend", "\(band.baselineDays)"))
                            .font(.caption)
                            .foregroundStyle(Color.pulseMuted)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .historyCard()
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(metric.title)
                .font(.headline)
            Spacer()
            Text(latestValue)
                .font(.title2.bold())
                .foregroundStyle(Color.pulseInk)
        }
    }
}

enum HistoricalHealthMetric: String, CaseIterable, Identifiable {
    case recovery
    case sleep
    case hrv
    case restingHeartRate
    case steps
    case respiratoryRate
    case nightlyLowHeartRate
    case vo2Max
    case activeEnergy

    var id: String { rawValue }

    init(_ metric: MetricKind) {
        switch metric {
        case .sleep: self = .sleep
        case .hrv: self = .hrv
        case .restingHeartRate: self = .restingHeartRate
        case .steps: self = .steps
        case .activeEnergy: self = .activeEnergy
        }
    }

    var title: String {
        L("historyMetric.\(rawValue).title")
    }

    /// 释义文案按主题存放在 Core 里，统计页和恢复分说明用的是同一份。
    /// 呼吸率、夜间最低心率、VO2max 还没写释义——返回 nil，页面就不放
    /// 问号卡和「这是什么」，而不是硬套一篇别的指标的释义。
    var topic: MetricTopic? {
        switch self {
        case .recovery: .recovery
        case .sleep: .sleep
        case .hrv: .hrv
        case .restingHeartRate: .restingHeartRate
        case .steps: .steps
        case .activeEnergy: .activeEnergy
        case .respiratoryRate, .nightlyLowHeartRate, .vo2Max: nil
        }
    }

    var symbol: String {
        switch self {
        case .recovery: "sparkles"
        case .sleep: "moon.zzz.fill"
        case .hrv: "waveform.path.ecg"
        case .restingHeartRate: "heart.fill"
        case .steps: "figure.walk"
        case .respiratoryRate: "lungs.fill"
        case .nightlyLowHeartRate: "moon.haze.fill"
        case .vo2Max: "figure.run"
        case .activeEnergy: "flame.fill"
        }
    }

    /// 只喂 Chart 的 LineMark/PointMark —— 图表数据系列，DESIGN.md 第 1 节
    /// 允许系统色。名字跟 SleepStageKind.chartColor 对齐，免得和界面上的
    /// tint 混为一谈（那些必须走 token）。
    var chartColor: Color {
        switch self {
        case .recovery: .pulseMintDark
        case .sleep: .indigo
        case .hrv: .pulseBlue
        case .restingHeartRate: .pulseCoral
        case .steps: .pulseAmberDark
        case .respiratoryRate: .teal
        case .nightlyLowHeartRate: .purple
        case .vo2Max: .orange
        case .activeEnergy: .pink
        }
    }

    func value(for record: DailyHealthRecord) -> Double? {
        switch self {
        case .recovery: record.recoveryScore.map(Double.init)
        case .sleep: record.sleepMinutes.map { Double($0) / 60 }
        case .hrv: record.hrvMilliseconds.map(Double.init)
        case .restingHeartRate: record.restingHeartRate.map(Double.init)
        case .steps: record.steps.map(Double.init)
        case .respiratoryRate: record.respiratoryRate
        case .nightlyLowHeartRate: record.nightlyLowHeartRate.map(Double.init)
        case .vo2Max: record.vo2Max
        case .activeEnergy: record.activeEnergyKilocalories.map(Double.init)
        }
    }

    /// Formats a raw chart value for the Y axis. Sleep is stored as decimal
    /// hours, which reads as a second unit next to the "9时15分" headline, so
    /// it is rendered back into hours and minutes.
    func axisLabel(for value: Double) -> String {
        switch self {
        case .sleep:
            let totalMinutes = Int((value * 60).rounded())
            let minutes = totalMinutes % 60
            return minutes == 0
                ? L("timeline.axis.sleepHour", "\(totalMinutes / 60)")
                : L("timeline.axis.sleepHourMinute", "\(totalMinutes / 60)", "\(minutes)")
        case .steps:
            return Int(value.rounded()).formatted()
        case .respiratoryRate, .vo2Max:
            // 呼吸率与 VO2max 一天到一天只差零点几，取整会画成平线。
            return value.formatted(.number.precision(.fractionLength(1)))
        default:
            return Int(value.rounded()).formatted()
        }
    }

    func label(for record: DailyHealthRecord) -> String? {
        switch self {
        case .recovery:
            record.recoveryScore.map { L("timeline.value.score", "\($0)") }
        case .sleep:
            record.sleepMinutes.map { L("timeline.value.sleepDuration", "\($0 / 60)", "\($0 % 60)") }
        case .hrv:
            record.hrvMilliseconds.map { L("timeline.value.hrv", "\($0)") }
        case .restingHeartRate:
            record.restingHeartRate.map { L("timeline.value.restingHeartRate", "\($0)") }
        case .steps:
            record.steps?.formatted()
        case .respiratoryRate:
            record.respiratoryRate.map {
                L("timeline.value.respiratoryRate", $0.formatted(.number.precision(.fractionLength(1))))
            }
        case .nightlyLowHeartRate:
            record.nightlyLowHeartRate.map { L("timeline.value.nightlyLowHeartRate", "\($0)") }
        case .vo2Max:
            record.vo2Max.map {
                L("timeline.value.vo2Max", $0.formatted(.number.precision(.fractionLength(1))))
            }
        case .activeEnergy:
            record.activeEnergyKilocalories.map { L("timeline.value.activeEnergy", "\($0)") }
        }
    }
}

private struct HealthChartPoint: Identifiable {
    let date: Date
    let value: Double
    var id: Date { date }
}

struct MealHistoryView: View {
    @EnvironmentObject private var store: AppStore
    @State private var window: HistoryWindow

    init(initialWindow: HistoryWindow = .thirtyDays) {
        _window = State(initialValue: initialWindow)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HistoryWindowPicker(selection: $window)
                if records.isEmpty {
                    HistoryEmptyState(
                        title: L("timeline.meal.emptyTitle"),
                        detail: L("timeline.meal.emptyDetail"),
                        symbol: "fork.knife"
                    )
                    .historyCard()
                } else {
                    HStack(spacing: 0) {
                        SummaryMetric(value: "\(records.count)", label: L("timeline.meal.summaryMeals"))
                        Divider().frame(height: 34)
                        SummaryMetric(value: "\(totalCalories)", label: L("timeline.meal.summaryCalories"))
                        Divider().frame(height: 34)
                        SummaryMetric(value: "\(dayGroups.count)", label: L("timeline.meal.summaryDays"))
                    }
                    .historyCard()

                    ForEach(dayGroups, id: \.date) { group in
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text(group.date.pulseFormatted(date: .complete, time: .omitted))
                                    .font(.headline)
                                Spacer()
                                Text("\(group.records.map(\.calories).reduce(0, +)) kcal")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Color.pulseMintDark)
                            }
                            ForEach(group.records.reversed()) { meal in
                                HStack {
                                    Image(systemName: "fork.knife.circle.fill")
                                        .foregroundStyle(Color.pulseMintDark)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(meal.title).font(.subheadline.weight(.semibold))
                                        Text(meal.timestamp, style: .time)
                                            .font(.caption)
                                            .foregroundStyle(Color.pulseMuted)
                                    }
                                    Spacer()
                                    Text("\(meal.calories) kcal").font(.subheadline)
                                }
                            }
                        }
                        .historyCard()
                    }
                }
                HistoricalDataFootnote()
            }
            .padding(20)
        }
        .background(Color.pulseSoft)
        .navigationTitle(L("timeline.meal.navTitle"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var records: [MealRecord] {
        store.state.mealRecords.filter { window.contains($0.timestamp) }
    }

    private var totalCalories: Int {
        records.map(\.calories).reduce(0, +)
    }

    private var dayGroups: [(date: Date, records: [MealRecord])] {
        let calendar = Calendar.autoupdatingCurrent
        return Dictionary(grouping: records) {
            calendar.startOfDay(for: $0.timestamp)
        }
        .map { (date: $0.key, records: $0.value.sorted { $0.timestamp < $1.timestamp }) }
        .sorted { $0.date > $1.date }
    }
}

struct BodyHistoryView: View {
    @EnvironmentObject private var store: AppStore
    @State private var window: HistoryWindow

    init(initialWindow: HistoryWindow = .thirtyDays) {
        _window = State(initialValue: initialWindow)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HistoryWindowPicker(selection: $window)
                historySection(
                    title: L("timeline.body.weightTitle"),
                    symbol: "scalemass.fill",
                    emptyText: L("timeline.body.weightEmpty")
                ) {
                    if !latestBodyValues.isEmpty {
                        // 体脂率和腰围加进来以后一行放不下五块，改成网格
                        // 换行，而不是把每块压到读不清。
                        LazyVGrid(
                            columns: Array(
                                repeating: GridItem(.flexible(), spacing: 10),
                                count: 3
                            ),
                            spacing: 10
                        ) {
                            ForEach(latestBodyValues, id: \.title) { item in
                                bodyValue(title: item.title, value: item.value)
                            }
                        }
                    }
                    Chart(weights) { item in
                        LineMark(
                            x: .value(L("timeline.chart.dateAxis"), item.timestamp),
                            y: .value(L("timeline.chart.weightAxis"), item.weightKilograms)
                        )
                        .foregroundStyle(Color.pulseBlue)
                        .interpolationMethod(.catmullRom)
                        PointMark(
                            x: .value(L("timeline.chart.dateAxis"), item.timestamp),
                            y: .value(L("timeline.chart.weightAxis"), item.weightKilograms)
                        )
                        .foregroundStyle(Color.pulseBlue)
                    }
                    .frame(height: 210)
                }

                HistoricalDataFootnote()
            }
            .padding(20)
        }
        .background(Color.pulseSoft)
        .navigationTitle(L("timeline.body.navTitle"))
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func historySection<Content: View>(
        title: String,
        symbol: String,
        emptyText: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let hasData = !weights.isEmpty
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: symbol)
                .font(.headline)
                .foregroundStyle(Color.pulseInk)
            if hasData {
                content()
            } else {
                HistoryEmptyState(
                    title: L("timeline.body.emptyTitle", title),
                    detail: emptyText,
                    symbol: symbol
                )
            }
        }
        .historyCard()
    }

    private var weights: [BodyMeasurement] {
        store.state.bodyMeasurements.filter { window.contains($0.timestamp) }
    }

    /// 体脂率和腰围不是每次称重都填，所以每项各取窗口内最近一次填过的
    /// 值，而不是从最后一条记录里读。
    private var latestBodyValues: [(title: String, value: String)] {
        guard let latest = weights.last else { return [] }
        var items: [(title: String, value: String)] = [
            (
                L("timeline.body.latestWeight"),
                "\(latest.weightKilograms.formatted(.number.precision(.fractionLength(1)))) kg"
            ),
        ]
        if let height = latest.heightCentimeters {
            items.append((
                L("timeline.body.height"),
                "\(height.formatted(.number.precision(.fractionLength(0...1)))) cm"
            ))
        }
        if let bmi = latest.bodyMassIndex {
            items.append((
                "BMI",
                bmi.formatted(.number.precision(.fractionLength(1)))
            ))
        }
        if let fat = weights.last(where: { $0.bodyFatPercentage != nil })?
            .bodyFatPercentage {
            items.append((
                L("timeline.body.bodyFat"),
                "\(fat.formatted(.number.precision(.fractionLength(1)))) %"
            ))
        }
        if let waistMeasurement = weights.last(where: {
            $0.waistCentimeters != nil
        }), let waist = waistMeasurement.waistCentimeters {
            items.append((
                L("timeline.body.waist"),
                "\(waist.formatted(.number.precision(.fractionLength(1)))) cm"
            ))
            if let ratio = waistMeasurement.waistToHeightRatio {
                items.append((
                    L("timeline.body.waistToHeight"),
                    ratio.formatted(.number.precision(.fractionLength(2)))
                ))
            }
        }
        return items
    }

    private func bodyValue(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(Color.pulseMuted)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.pulseInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.pulseSoft, in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Shared by the history charts and the detail views: an explained blank state
/// instead of an empty axis grid, which reads as a broken chart.
struct HistoryEmptyState: View {
    let title: String
    let detail: String
    let symbol: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 30))
                .foregroundStyle(Color.pulseMuted)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.pulseInk)
            Text(detail)
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
    }
}

private struct HistoricalDataFootnote: View {
    var body: some View {
        Label(
            L("timeline.footnote.storage"),
            systemImage: "lock.fill"
        )
        .font(.caption)
        .foregroundStyle(Color.pulseMuted)
    }
}

extension View {
    func historyCard() -> some View {
        padding(16)
            .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
            .overlay { RoundedRectangle(cornerRadius: 20).stroke(Color.pulseLine) }
    }
}

struct TimelineEventRow: View {
    let event: TimelineExperience
    var compact = false

    init(event: TimelineExperience, compact: Bool = false) {
        self.event = event
        self.compact = compact
    }

    init(event: TimelineEvent, compact: Bool = false) {
        self.event = TimelineExperience(stored: event)
        self.compact = compact
    }

    /// 不缓存成 `static let`：切语言后 12/24 小时制要跟着变，缓存下来的
    /// formatter 会一直用旧 locale。
    private static var timeFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = LocalizationStore.shared.locale
        // `j` 让系统按 locale 选 12 或 24 小时制；写死 `HH` 的话英文用户看到
        // 的是 `19:30` 而不是 `7:30 PM`。
        formatter.setLocalizedDateFormatFromTemplate("jmm")
        return formatter
    }

    var body: some View {
        HStack(spacing: compact ? 8 : 10) {
            Text(Self.timeFormatter.string(from: event.timestamp))
                .font(.system(size: compact ? 10 : 11))
                .foregroundStyle(Color.pulseMuted)
                .frame(width: compact ? 56 : 64, alignment: .trailing)

            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)

            Image(systemName: symbol)
                .font(.system(size: compact ? 13 : 15))
                .foregroundStyle(tint)
                .frame(width: compact ? 30 : 34, height: compact ? 30 : 34)
                .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 11))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(event.title)
                        .font(.system(size: compact ? 12 : 13, weight: .semibold))
                        .foregroundStyle(Color.pulseInk)
                    if event.isAutomatic {
                        Text(L("timeline.event.auto"))
                            .font(.system(size: compact ? 8 : 9, weight: .semibold))
                            .foregroundStyle(Color.pulseMintDark)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.pulseMintSoft, in: Capsule())
                    }
                }
                Text(event.subtitle)
                    .font(.system(size: compact ? 9 : 10))
                    .foregroundStyle(Color.pulseMuted)
                    .lineLimit(1)
                if !compact, let source = event.source {
                    Label(source, systemImage: "link")
                        .font(.system(size: 9))
                        .foregroundStyle(Color.pulseMuted)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 2)

            if let trailing = event.trailing {
                Text(trailing)
                    .font(.system(size: compact ? 9 : 10))
                    .foregroundStyle(Color.pulseMuted)
            }
        }
        .frame(minHeight: compact ? 49 : 62)
    }

    private var symbol: String {
        switch event.semantic {
        case .sleep: "bed.double.fill"
        case .meal: "fork.knife"
        case .calendar: "calendar"
        case .movement: "figure.walk"
        case .caffeine: "cup.and.saucer"
        case .sedentary: "chair.lounge.fill"
        case .mood: "face.smiling"
        }
    }

    /// 七种事件、四个色相，所以按语义分组而不是一类一色：mint 是你主动
    /// 做的事，blue 是中性记录，amber 是值得留意的，coral 是主观感受。
    /// 每行还有各自的图标，颜色是加强而不是唯一区分。这里不用系统色——
    /// DESIGN.md 第 1 节只在图表数据系列里允许 `.indigo` 这类。
    private var tint: Color {
        switch event.semantic {
        // Amber matches the home card these stretches also feed, so the two
        // screens read as the same data.
        case .sedentary: .pulseAmber
        case .sleep: .pulseBlue
        case .meal: .pulseMint
        case .calendar: .pulseBlue
        case .movement: .pulseMint
        case .caffeine: .pulseAmber
        case .mood: .pulseCoral
        }
    }
}

private struct SummaryMetric: View {
    let value: String
    let label: String

    var body: some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.headline)
                .foregroundStyle(Color.pulseMintDark)
            Text(label)
                .font(.caption2)
                .foregroundStyle(Color.pulseMuted)
        }
        .frame(maxWidth: .infinity)
    }
}


/// 指标释义与改进建议。统计页、睡眠详情页、恢复分说明卡共用同一块——
/// 同一个指标在三处给出不同说法，是这类内容最容易出的岔子。
///
/// 只放两块：一句「这是什么」和「能做什么」的清单，完整释义（怎么测的、
/// 怎么进分数、依据强度）仍在问号那张卡里，点一下就到。曲线下面塞满全文
/// 只会让人划过去。
struct MetricPrimerSection: View {
    let topic: MetricTopic
    @EnvironmentObject private var store: AppStore
    @State private var showsDefinition = false

    private var definition: MetricDefinition {
        MetricExplainer.definition(for: topic)
    }

    /// 今天这个数相对这个人自己的位置。恢复分和可比性没有高低可言，
    /// 那两处只显示释义。
    private var standing: MetricStanding? {
        MetricExplainer.standing(for: topic, history: store.state.healthHistory)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("metricInfo.whatItIs"))
                    .font(.headline)
                    .foregroundStyle(Color.pulseInk)

                // 「这是什么」之前先回答「我这个数怎么样」：看完曲线的人
                // 第一个问题是高了还是低了，不是定义。
                if let standing {
                    Text(standing.summary)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.pulseInk)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(L("metricStanding.caption"))
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    Divider()
                }

                Text(definition.whatItIs)
                    .font(.subheadline)
                    .foregroundStyle(Color.pulseInk.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
                Button(L("metricInfo.readFullDefinition")) {
                    showsDefinition = true
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.pulseMintDark)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).stroke(Color.pulseLine) }

            if !definition.improvements.isEmpty {
                MetricImprovementSection(definition: definition)
            }
        }
        .sheet(isPresented: $showsDefinition) {
            MetricDefinitionView(definition: definition)
        }
    }
}
