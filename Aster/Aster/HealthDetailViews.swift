import Charts
import SwiftUI

struct SleepDetailView: View {
    @EnvironmentObject private var store: AppStore
    @State private var showNapEntry = false
    @State private var trendWindow: HistoryWindow = .thirtyDays

    private var sleep: SleepDetailSnapshot {
        store.state.healthDetails.sleep
    }

    private var todayNaps: [SleepNapSession] {
        store.state.naps(on: Date())
    }

    private var todayNapMinutes: Int {
        store.state.todayNapMinutes()
    }

    private var totalSleepMinutes: Int {
        store.state.todayTotalSleepMinutes()
    }

    private var todayMainSleepMinutes: Int {
        store.state.todayMainSleepMinutes()
    }

    private var nightSleepValue: String {
        todayMainSleepMinutes > 0 ? minutes(todayMainSleepMinutes) : "—"
    }

    private var napSleepValue: String {
        todayNaps.isEmpty ? "—" : minutes(todayNapMinutes)
    }

    private var totalSleepValue: String {
        totalSleepMinutes > 0 ? minutes(totalSleepMinutes) : "—"
    }

    // 与其他详情页同一套 pulse token；睡眠此前是全 App 唯一的
    // 自定义深色渐变页，见 DESIGN.md 第 1 节。
    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                MockAccountInlineNotice()
                sourceBadge(
                    sleep.isLive || todayNaps.contains { $0.origin == .device },
                    text: sleep.isLive ? sleep.source : todayNaps.first?.source ?? sleep.source
                )
                napSummary
                if sleep.asleepMinutes == 0 && todayNaps.isEmpty {
                    ContentUnavailableView(
                        L("healthDetail.sleepEmptyTitle"),
                        systemImage: "moon.zzz",
                        description: Text(L("healthDetail.sleepEmptyDetail"))
                    )
                    .padding(.vertical, 36)
                } else {
                    if sleep.asleepMinutes > 0 {
                        if sleep.source == HealthSourceID.band {
                            Text(L("band.sleepNote")).font(.caption).foregroundStyle(Color.pulseMuted)
                            stages
                        } else {
                        scoreRing
                        scorecard
                        HStack(spacing: 12) {
                            metricCard(
                                sleep.hasStageBreakdown ? L("healthDetail.timeInBed") : L("healthDetail.dataGranularity"),
                                sleep.hasStageBreakdown
                                    ? minutes(sleep.timeInBedMinutes)
                                    : L("healthDetail.totalDurationOnly"),
                                sleep.hasStageBreakdown
                                    ? "bed.double.fill"
                                    : "waveform.path"
                            )
                            metricCard(L("healthDetail.nightSleep"), nightSleepValue, "moon.stars.fill")
                        }
                        if sleep.hasStageBreakdown {
                            Label(
                                L("healthDetail.sleepDurationDifferenceNote"),
                                systemImage: "info.circle"
                            )
                            .font(.caption)
                            .foregroundStyle(Color.pulseMuted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        guidance
                        if sleep.hasStageBreakdown {
                            stages
                        } else {
                            Label(
                                L("healthDetail.durationOnlySourceNote"),
                                systemImage: "info.circle"
                            )
                            .font(.subheadline)
                            .foregroundStyle(Color.pulseMuted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                            .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
                            .overlay {
                                RoundedRectangle(cornerRadius: 18).stroke(Color.pulseLine)
                            }
                        }
                        }
                    }
                    napSessions
                }
                sleepTrend

                // 睡眠分说完之后，接着要问的是「怎么睡得更好」。
                // 和统计页共用同一块，避免同一个指标两处两种说法。
                MetricPrimerSection(topic: .sleep)

                Text(L("healthDetail.napScoreDisclaimer"))
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
            }
            .padding(20)
        }
        .background(Color.pulseSoft)
        .navigationTitle(L("healthDetail.sleepTitle"))
        .navigationBarTitleDisplayMode(.inline)
        .hidesRootTabBar()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showNapEntry = true
                } label: {
                    Label(L("healthDetail.recordNap"), systemImage: "plus.circle")
                }
                .frame(minWidth: 44, minHeight: 44)
            }
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    // 首页顶部的睡眠卡现在直接进这一页，睡眠趋势就落在这里；
                    // 默认打开恢复分会让人以为点错了。
                    HealthMetricHistoryView(initialMetric: .sleep)
                } label: {
                    Label(L("healthDetail.history"), systemImage: "clock.arrow.circlepath")
                }
            }
        }
        .sheet(isPresented: $showNapEntry) {
            NapEntrySheet()
                .environmentObject(store)
        }
    }

    private var trendRecords: [DailyHealthRecord] {
        store.state.healthHistory.filter { trendWindow.contains($0.date) }
    }

    /// 曲线长在详情页里，而不是让人再跳一次「历史」才看得到趋势：
    /// 「昨晚怎么样」和「最近怎么样」是同一个问题的两个时间尺度。
    /// 工具栏的「历史」仍在，那是去跟其他指标对照用的。
    ///
    /// 总时长回答「睡了多久」，阶段曲线回答「睡得有多深」；两张图共用同一个
    /// 时间窗，切一次就一起变，所以时间选择器放在它们上面而不是各挂一个。
    private var sleepTrend: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("healthDetail.sleepTrend"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.pulseInk)

            HistoryWindowPicker(selection: $trendWindow)

            MetricTrendSection(metric: .sleep, records: trendRecords)

            SleepStageTrendChart(records: trendRecords)
        }
    }

    private var napSummary: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("healthDetail.todaySleep")).font(.headline).foregroundStyle(Color.pulseInk)
                Spacer()
                Button {
                    showNapEntry = true
                } label: {
                    Label(L("healthDetail.recordNap"), systemImage: "plus")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.pulseBlueDark)
                .frame(minWidth: 44, minHeight: 44)
            }
            HStack(spacing: 10) {
                metricCard(L("healthDetail.nightSleep"), nightSleepValue, "moon.fill")
                metricCard(L("healthDetail.todayNap"), napSleepValue, "powersleep")
            }
            metricCard(L("healthDetail.todaySleepTotal"), totalSleepValue, "clock.badge.checkmark")
        }
    }

    private var napSessions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("healthDetail.todayNap")).font(.headline).foregroundStyle(Color.pulseInk)
            if todayNaps.isEmpty {
                Text(L("healthDetail.napEmptyNote"))
                    .font(.subheadline)
                    .foregroundStyle(Color.pulseMuted)
            } else {
                ForEach(todayNaps) { nap in
                    HStack(spacing: 12) {
                        Image(systemName: nap.origin == .manual ? "hand.tap.fill" : "watch.analog")
                            .foregroundStyle(Color.pulseBlueDark)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L("healthDetail.napDuration", "\(nap.durationMinutes)"))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.pulseInk)
                            Text("\(nap.startedAt.pulseFormatted(date: .omitted, time: .shortened))–\(nap.endedAt.pulseFormatted(date: .omitted, time: .shortened)) · \(nap.source)")
                                .font(.caption)
                                .foregroundStyle(Color.pulseMuted)
                        }
                        Spacer()
                        if nap.origin == .manual {
                            Button(role: .destructive) {
                                _ = store.removeManualNap(id: nap.id)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .frame(minWidth: 44, minHeight: 44)
                            .accessibilityLabel(
                                L(
                                    "healthDetail.deleteNapAccessibility",
                                    nap.startedAt.pulseFormatted(date: .omitted, time: .shortened),
                                    "\(nap.durationMinutes)"
                                )
                            )
                        }
                    }
                    if nap.id != todayNaps.last?.id {
                        Divider()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).stroke(Color.pulseLine) }
    }

    private var scoreRing: some View {
        ZStack {
            Circle().stroke(Color.pulseLine, lineWidth: 18)
            Circle()
                .trim(from: 0, to: Double(sleep.qualityScore) / 100)
                .stroke(
                    LinearGradient(
                        colors: [.pulseBlue, .pulseMint],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    style: StrokeStyle(lineWidth: 18, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
            VStack {
                Text("\(sleep.qualityScore)%")
                    .font(.system(size: 46, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.pulseInk)
                Text(sleep.hasStageBreakdown ? L("healthDetail.sleepQuality") : L("healthDetail.durationCompletion"))
                    .font(.subheadline)
                    .foregroundStyle(Color.pulseMuted)
            }
        }
        .frame(width: 190, height: 190)
        .padding(.vertical, 8)
    }

    /// CareX-style scorecard: each contributor as 得分/满分 so the ring above
    /// explains itself. Rows come from the core model and always sum to the
    /// displayed score; duration-only sources get a single degraded row.
    private var scorecard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("healthDetail.scoreComposition")).font(.headline).foregroundStyle(Color.pulseInk)
            ForEach(sleep.scoreBreakdown) { component in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(component.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.pulseInk)
                        Spacer()
                        Text(scoreLabel(component))
                            .font(.subheadline.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(
                                component.isPenalty && component.earnedScore < 0
                                    ? Color.pulseAmberDark
                                    : Color.pulseBlueDark
                            )
                    }
                    if !component.isPenalty {
                        ProgressView(
                            value: Double(max(component.earnedScore, 0)),
                            total: Double(max(component.maximumScore, 1))
                        )
                        .tint(Color.pulseBlue)
                    }
                    Text(component.observedValue)
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if component.id != sleep.scoreBreakdown.last?.id {
                    Divider()
                }
            }
            // 规则解释默认折叠：页面只留数字和观测值。
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(sleep.scoreBreakdown) { component in
                        Text(L("healthDetail.componentExplanation", component.title, component.explanation))
                    }
                }
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 6)
            } label: {
                Text(L("healthDetail.scoringRules"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.pulseMuted)
            }
            .tint(Color.pulseMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).stroke(Color.pulseLine) }
    }

    private func scoreLabel(_ component: SleepScoreComponent) -> String {
        if component.isPenalty {
            return component.earnedScore == 0
                ? L("healthDetail.noPenalty")
                : L("healthDetail.scorePoints", "\(component.earnedScore)")
        }
        return "\(component.earnedScore)/\(component.maximumScore)"
    }

    private var guidance: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("healthDetail.todayGuidance")).font(.headline).foregroundStyle(Color.pulseInk)
            Text(
                sleep.asleepMinutes >= 420
                    ? L("healthDetail.guidanceAdequate")
                    : L("healthDetail.guidanceShort")
            )
            .font(.subheadline)
            .foregroundStyle(Color.pulseInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.pulseBlueSoft, in: RoundedRectangle(cornerRadius: 18))
    }

    private var stages: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("healthDetail.sleepStages")).font(.headline).foregroundStyle(Color.pulseInk)
            ForEach(SleepStageKind.allCases.filter { sleep.source != HealthSourceID.band || sleep.stageMinutes[$0] != nil }, id: \.self) { stage in
                let value = sleep.stageMinutes[stage] ?? 0
                HStack {
                    Text(stage.title).frame(width: 72, alignment: .leading)
                    GeometryReader { proxy in
                        Capsule()
                            .fill(stage.chartColor)
                            .frame(
                                width: max(
                                    4,
                                    proxy.size.width * CGFloat(value) /
                                        CGFloat(max(sleep.timeInBedMinutes, 1))
                                )
                            )
                    }
                    .frame(height: 9)
                    Text(L("healthDetail.minutesShort", "\(value)")).frame(width: 52, alignment: .trailing)
                }
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).stroke(Color.pulseLine) }
    }

    private func metricCard(_ title: String, _ value: String, _ symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol)
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
            Text(value)
                .font(.title3.bold())
                .foregroundStyle(Color.pulseInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).stroke(Color.pulseLine) }
    }

}

/// 深睡 / REM / 核心睡眠 的多日走势。
///
/// 只画真的拿到过分期的日子：来源没返回分期时这些字段是 nil，跳过而不是
/// 补 0——把「没测到」画成「一分钟深睡都没有」是这个 App 最不该犯的错。
/// 分期字段是后加的，老记录一律没有，所以下方会说明覆盖了几天。
private struct SleepStageTrendChart: View {
    let records: [DailyHealthRecord]

    /// 核心睡眠排在最后：它的数值比另外两段大一截，先画深睡和 REM
    /// 能让图例顺序和用户真正关心的顺序一致。
    private static let stages: [SleepStageKind] = [.deep, .rem, .core]

    private var staged: [DailyHealthRecord] {
        records.filter(\.hasSleepStages)
    }

    private func minutes(
        _ stage: SleepStageKind,
        in record: DailyHealthRecord
    ) -> Int? {
        switch stage {
        case .core: record.coreSleepMinutes
        case .deep: record.deepSleepMinutes
        case .rem: record.remSleepMinutes
        case .awake: nil
        }
    }

    private var latestSummary: String? {
        guard let latest = staged.last else { return nil }
        let parts = [SleepStageKind.deep, .rem].compactMap { stage -> String? in
            minutes(stage, in: latest).map { L("healthDetail.stageMinutes", stage.title, "\($0)") }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("healthDetail.sleepStages"))
                    .font(.headline)
                Spacer()
                if let latestSummary {
                    Text(latestSummary)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.pulseInk)
                }
            }

            if staged.isEmpty {
                note(
                    L("healthDetail.stageTrendNoStages")
                )
            } else if staged.count < 2 {
                note(L("healthDetail.stageTrendOneDay"))
            } else {
                chart

                if staged.count < records.count {
                    note(
                        L(
                            "healthDetail.stageTrendCoverage",
                            "\(records.count)",
                            "\(staged.count)"
                        )
                    )
                }
            }
        }
        .historyCard()
    }

    private var chart: some View {
        Chart {
            ForEach(Self.stages, id: \.self) { stage in
                ForEach(staged) { record in
                    if let value = minutes(stage, in: record) {
                        LineMark(
                            x: .value(L("healthDetail.chartDate"), record.date),
                            y: .value(L("healthDetail.chartMinutes"), value),
                            series: .value(L("healthDetail.chartStage"), stage.title)
                        )
                        .foregroundStyle(by: .value(L("healthDetail.chartStage"), stage.title))
                        .interpolationMethod(.catmullRom)
                    }
                }
            }
        }
        .chartForegroundStyleScale(
            domain: Self.stages.map(\.title),
            range: Self.stages.map(\.chartColor)
        )
        .chartLegend(position: .bottom, alignment: .leading, spacing: 8)
        .frame(height: 200)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) {
                AxisGridLine().foregroundStyle(Color.pulseLine)
                AxisValueLabel(format: .dateTime.month().day())
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(Color.pulseLine)
                if let raw = value.as(Int.self) {
                    AxisValueLabel { Text(L("healthDetail.minutesShort", "\(raw)")) }
                }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(Color.pulseMuted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// 图表数据系列允许系统色（DESIGN.md 第 1 节）。阶段条和阶段趋势图共用
// 这一份映射：同一页里「深度睡眠」不能上下两处是两个颜色。
extension SleepStageKind {
    var chartColor: Color {
        switch self {
        case .awake: .orange
        case .core: .blue
        case .deep: .indigo
        case .rem: .purple
        }
    }
}

private struct NapEntrySheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var startedAt: Date
    @State private var endedAt: Date
    @State private var saveFailed = false

    init(now: Date = Date()) {
        _startedAt = State(initialValue: now.addingTimeInterval(-10 * 60))
        _endedAt = State(initialValue: now)
    }

    private var intervalIsValid: Bool {
        endedAt > startedAt &&
            endedAt <= Date() &&
            endedAt.timeIntervalSince(startedAt) >= 60 &&
            endedAt.timeIntervalSince(startedAt) <= 180 * 60
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(L("healthDetail.napTimeSection")) {
                    DatePicker(L("healthDetail.napStart"), selection: $startedAt, in: ...Date())
                    DatePicker(L("healthDetail.napEnd"), selection: $endedAt, in: ...Date())
                    if intervalIsValid {
                        LabeledContent(
                            L("healthDetail.napLength"),
                            value: L("healthDetail.napMinutes", "\(max(1, Int((endedAt.timeIntervalSince(startedAt) / 60).rounded())))")
                        )
                    }
                }
                Section {
                    Text(L("healthDetail.napManualNote"))
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                    if saveFailed {
                        Text(store.integrationMessage ?? L("healthDetail.napSaveFailed"))
                            .font(.caption)
                            .foregroundStyle(Color.pulseCoralDark)
                    }
                }
            }
            .navigationTitle(L("healthDetail.recordNap"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("healthDetail.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("healthDetail.save")) {
                        if store.recordManualNap(
                            startedAt: startedAt,
                            endedAt: endedAt
                        ) {
                            dismiss()
                        } else {
                            saveFailed = true
                        }
                    }
                    .disabled(!intervalIsValid)
                }
            }
        }
    }
}

struct NutritionDetailView: View {
    @EnvironmentObject private var store: AppStore

    private var todayMeals: [MealRecord] {
        store.state.mealRecords.filter {
            Calendar.autoupdatingCurrent.isDateInToday($0.timestamp)
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                MockAccountInlineNotice()
                // The badge tracks the meal log, not the health sync: with no
                // meals logged there is no "真实数据" to vouch for. And a
                // 0 / 2,000 kcal ring with 0 g macros reads as "you ate
                // nothing", which is the missing-is-not-zero mistake this app
                // exists to avoid.
                nutritionSourceBadge
                if todayMeals.isEmpty {
                    HistoryEmptyState(
                        title: L("healthDetail.mealEmptyTitle"),
                        detail: L("healthDetail.mealEmptyDetail"),
                        symbol: "fork.knife"
                    )
                    .historyCard()
                } else {
                    nutritionSummary
                }
            }
            .padding(20)
        }
        .background(Color.pulseSoft)
        .navigationTitle(L("healthDetail.nutritionTitle"))
        .navigationBarTitleDisplayMode(.inline)
        .hidesRootTabBar()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    MealHistoryView()
                } label: {
                    Label(L("healthDetail.history"), systemImage: "clock.arrow.circlepath")
                }
            }
        }
    }

    private var nutritionSourceBadge: some View {
        let text = store.showsMockAttribution
            ? L("healthDetail.mealBadgeMock")
            : todayMeals.isEmpty
                ? L("healthDetail.mealBadgeEmpty")
                : L("healthDetail.mealBadgeReal")
        return Label(
            text,
            systemImage: store.showsMockAttribution
                ? "testtube.2"
                : todayMeals.isEmpty
                    ? "info.circle"
                    : "checkmark.shield.fill"
        )
        .font(.caption.weight(.semibold))
        .foregroundStyle(
            store.showsMockAttribution
                ? Color.pulseBlueDark
                : todayMeals.isEmpty
                    ? Color.pulseMuted
                    : Color.pulseMintDark
        )
    }

    private var nutritionSummary: some View {
        VStack(spacing: 18) {
                ZStack {
                    Circle().stroke(Color.pulseLine, lineWidth: 18)
                    Circle()
                        .trim(from: 0, to: min(store.todayNutrition.goalProgress, 1))
                        .stroke(
                            LinearGradient(
                                // 和下方宏量营养图例同三色：环上出现图例里
                                // 没有的粉色，等于多编码了一个不存在的分类。
                                colors: [.pulseBlue, .pulseMint, .pulseAmber],
                                startPoint: .leading,
                                endPoint: .trailing
                            ),
                            style: StrokeStyle(lineWidth: 18, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                    VStack {
                        Text("\(store.todayNutrition.calories)")
                            .font(.system(size: 44, weight: .bold, design: .rounded))
                        Text("/ \(store.todayNutrition.calorieGoal) kcal")
                            .font(.caption)
                            .foregroundStyle(Color.pulseMuted)
                    }
                }
                .frame(width: 190, height: 190)

                if store.todayNutrition.hasCompleteMacroData {
                    HStack(spacing: 10) {
                        macro(L("healthDetail.macroProtein"), store.todayNutrition.proteinGrams, .pulseMint)
                        macro(L("healthDetail.macroCarbs"), store.todayNutrition.carbohydrateGrams, .pulseBlue)
                        macro(L("healthDetail.macroFat"), store.todayNutrition.fatGrams, .pulseAmber)
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text(L("healthDetail.todayMeals")).font(.headline)
                    ForEach(todayMeals) { meal in
                        HStack {
                            Image(systemName: "fork.knife.circle.fill")
                                .foregroundStyle(Color.pulseMintDark)
                            VStack(alignment: .leading) {
                                Text(meal.title).font(.subheadline.weight(.semibold))
                                Text(meal.timestamp, style: .time)
                                    .font(.caption)
                                    .foregroundStyle(Color.pulseMuted)
                            }
                            Spacer()
                            Text("\(meal.calories) kcal").font(.subheadline)
                        }
                        if meal.id != todayMeals.last?.id {
                            Divider()
                        }
                    }
                }
                .padding(16)
                .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
                .overlay { RoundedRectangle(cornerRadius: 20).stroke(Color.pulseLine) }
        }
    }

    private func macro(_ title: String, _ value: Double, _ color: Color) -> some View {
        VStack(spacing: 6) {
            Text("\(value.formatted(.number.precision(.fractionLength(0)))) g")
                .font(.headline)
            Text(title).font(.caption).foregroundStyle(Color.pulseMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
    }
}

struct BodyAgeDetailView: View {
    @EnvironmentObject private var store: AppStore
    @State private var showBasicsEditor = false
    @State private var showLabReportImport = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                MockAccountInlineNotice()
                Text(L("phenoAge.introduction"))
                    .font(.subheadline)
                    .foregroundStyle(Color.pulseMuted)
                    .fixedSize(horizontal: false, vertical: true)
                phenoAgeCard
                if !store.state.phenoAgeAlgorithmChanges.isEmpty {
                    algorithmChangeCard
                }
                personalBasicsCard
                labReportsCard
                Text(L("phenoAge.requiredBiomarkers"))
                    .font(.title3.bold())
                    .foregroundStyle(Color.pulseInk)
                VStack(spacing: 10) {
                    ForEach(PhenoAgeBiomarker.allCases) { biomarker in
                        biomarkerRow(biomarker)
                    }
                }
                phenoAgeMethodCard
            }
            .padding(20)
        }
        .background(Color.pulseSoft)
        .navigationTitle(L("healthDetail.bodyAgeTitle"))
        .navigationBarTitleDisplayMode(.inline)
        .hidesRootTabBar()
        .sheet(isPresented: $showBasicsEditor) {
            PersonalBasicsSheet()
                .environmentObject(store)
        }
        .sheet(isPresented: $showLabReportImport) {
            LabReportImportView()
                .environmentObject(store)
        }
    }

    private var labReportsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("lab.reports.title"))
                    .font(.headline)
                    .foregroundStyle(Color.pulseInk)
                Spacer()
                Button(L("lab.import.title")) { showLabReportImport = true }
                    .font(.subheadline)
            }
            if store.state.labReports.isEmpty {
                Text(L("lab.reports.empty"))
                    .font(.subheadline)
                    .foregroundStyle(Color.pulseMuted)
            } else {
                ForEach(store.state.labReports.reversed()) { report in
                    NavigationLink {
                        LabReportDetailView(reportID: report.id)
                            .environmentObject(store)
                    } label: {
                        HStack {
                            Text(report.collectedAt.formatted(date: .abbreviated, time: .omitted))
                                .foregroundStyle(Color.pulseInk)
                            Spacer()
                            Text(L("lab.reports.resultCount", report.results.count))
                                .foregroundStyle(Color.pulseMuted)
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(Color.pulseMuted)
                        }
                        .font(.subheadline)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).stroke(Color.pulseLine) }
    }

    /// 算法变了要主动说，而且要说清改了什么——承诺 2 的第三种情形。
    /// 数字动了却不解释，用户只会以为是身体变了。
    private var algorithmChangeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(L("phenoAge.algorithmChanged"), systemImage: "function")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.pulseAmberDark)
            ForEach(store.state.phenoAgeAlgorithmChanges, id: \.self) { version in
                Text(L("phenoAge.algorithm.v\(version).change"))
                    .font(.subheadline)
                    .foregroundStyle(Color.pulseInk.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(L("phenoAge.algorithmAcknowledge")) {
                store.acknowledgePhenoAgeAlgorithm()
            }
            .font(.subheadline.weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.pulseAmberSoft, in: RoundedRectangle(cornerRadius: 18))
    }

    private var phenoAgeCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("phenoAge.yourAge"))
                .font(.headline)
                .foregroundStyle(Color.pulseInk)
            if let age = store.state.phenoAge() {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(age.formatted(.number.precision(.fractionLength(1))))
                        .font(.system(size: 52, weight: .bold, design: .rounded))
                    Text(L("healthDetail.yearsUnit"))
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Color.pulseMuted)
                }
                Text(L("phenoAge.resultNote"))
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
            } else {
                Image(systemName: "lock")
                    .font(.title)
                    .foregroundStyle(Color.pulseMuted)
                Text(
                    store.state.birthDate == nil
                        ? L("phenoAge.needsBirthDate")
                        : L(
                            "phenoAge.needsBiomarkers",
                            store.state.phenoAgeInputs.missingBiomarkers.count
                        )
                )
                .font(.subheadline)
                .foregroundStyle(Color.pulseMuted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).stroke(Color.pulseLine) }
    }

    private var personalBasicsCard: some View {
        Button {
            showBasicsEditor = true
        } label: {
            VStack(spacing: 0) {
                HStack {
                    Label(L("basics.dob"), systemImage: "calendar")
                    Spacer()
                    Text(
                        store.state.birthDate?.formatted(date: .abbreviated, time: .omitted)
                            ?? L("phenoAge.notSet")
                    )
                    .foregroundStyle(Color.pulseMuted)
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                }
                .padding(16)
            }
            .foregroundStyle(Color.pulseInk)
            .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).stroke(Color.pulseLine) }
        }
        .buttonStyle(.plain)
    }

    /// 点进去是释义页而不是直接弹输入框：一个数字本身说明不了什么，
    /// 用户需要先看到它的出处、参考区间和影响因素，改值在那一页里做。
    private func biomarkerRow(_ biomarker: PhenoAgeBiomarker) -> some View {
        NavigationLink {
            BiomarkerDetailView(biomarker: biomarker)
                .environmentObject(store)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(biomarker.title)
                        .font(.headline)
                        .foregroundStyle(Color.pulseInk)
                    if let value = store.state.phenoAgeInputs[biomarker] {
                        Text("\(value.formatted(.number.precision(.fractionLength(0...2)))) \(biomarker.unit)")
                            .font(.subheadline)
                            .foregroundStyle(Color.pulseBlueDark)
                    } else {
                        Text(L("phenoAge.addBiomarker"))
                            .font(.caption)
                            .foregroundStyle(Color.pulseMuted)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.pulseMuted)
            }
            .padding(16)
            .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).stroke(Color.pulseLine) }
        }
        .buttonStyle(.plain)
    }

    private var phenoAgeMethodCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(L("healthDetail.methodDisclosureTitle"), systemImage: "text.book.closed")
                .font(.headline)
            Text(L("phenoAge.method"))
            Text(L("phenoAge.disclaimer"))
                .foregroundStyle(Color.pulseCoralDark)
        }
        .font(.caption)
        .foregroundStyle(Color.pulseMuted)
        .padding(16)
        .background(Color.pulseSurfaceRaised, in: RoundedRectangle(cornerRadius: 18))
    }

}

/// 功能年龄：七项自测体能。结构对齐参考实现——结果、趋势、必需测试列表、
/// 常见问题、重要提示；每一项测试自己是一页，分「录入 / 怎么测 / 参考区间」
/// 三个标签。
struct FunctionalAgeDetailView: View {
    @EnvironmentObject private var store: AppStore
    @State private var showBasicsEditor = false
    @State private var pendingDeletion: FunctionalAgeMeasurement?

    /// 下肢那一项当前用哪套测法。名字、单位、常模都跟着它走。
    private var sitAndRiseProtocol: SitAndRiseProtocol {
        store.state.functionalAgeInputs.sitAndRiseProtocol
    }

    private var history: [FunctionalAgeMeasurement] {
        store.state.functionalAgeHistory
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(L("functionalAge.introduction"))
                    .font(.subheadline)
                    .foregroundStyle(Color.pulseMuted)
                    .fixedSize(horizontal: false, vertical: true)
                resultCard
                if !history.isEmpty {
                    trendCard
                }
                basicsCard
                Text(L("functionalAge.requiredTests"))
                    .font(.title3.bold())
                    .foregroundStyle(Color.pulseInk)
                VStack(spacing: 10) {
                    ForEach(FunctionalTest.allCases) { test in
                        testRow(test)
                    }
                }
                Text(L("functionalAge.faq.title"))
                    .font(.title3.bold())
                    .foregroundStyle(Color.pulseInk)
                VStack(spacing: 10) {
                    ForEach(Self.faqKeys, id: \.self) { key in
                        faqRow(key)
                    }
                }
                disclaimerCard
            }
            .padding(20)
        }
        .background(Color.pulseSoft)
        .navigationTitle(L("functionalAge.title"))
        .navigationBarTitleDisplayMode(.inline)
        .hidesRootTabBar()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                // 参考实现在标题栏挂一个「Private」；这里的七个数确实只在本机
                // 加密状态里，说得起这句话。
                Label(L("functionalAge.private"), systemImage: "lock")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.pulseMuted)
                    .labelStyle(.titleAndIcon)
            }
        }
        .sheet(isPresented: $showBasicsEditor) {
            PersonalBasicsSheet()
                .environmentObject(store)
        }
    }

    private var resultCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("functionalAge.yourAge"))
                .font(.headline)
                .foregroundStyle(Color.pulseInk)
            if let age = store.state.functionalAge() {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(age.formatted(.number.precision(.fractionLength(1))))
                        .font(.system(size: 52, weight: .bold, design: .rounded))
                    Text(L("healthDetail.yearsUnit"))
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Color.pulseMuted)
                }
                if let chronological = store.state.chronologicalAge() {
                    Text(comparisonText(age: age, chronologicalAge: chronological))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(
                            age > Double(chronological) ? Color.pulseCoralDark : Color.pulseMintDark
                        )
                }
                Text(L("functionalAge.resultNote"))
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
            } else {
                Image(systemName: "lock")
                    .font(.title)
                    .foregroundStyle(Color.pulseMuted)
                Text(
                    store.state.birthDate == nil
                        ? L("functionalAge.needsBirthDate")
                        : L(
                            "functionalAge.needsTests",
                            store.state.functionalAgeInputs.missingTests.count
                        )
                )
                .font(.subheadline)
                .foregroundStyle(Color.pulseMuted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).stroke(Color.pulseLine) }
    }

    private func comparisonText(age: Double, chronologicalAge: Int) -> String {
        let delta = age - Double(chronologicalAge)
        if abs(delta) < 0.5 {
            return L("functionalAge.compare.onPar")
        }
        let years = abs(delta).formatted(.number.precision(.fractionLength(1)))
        return delta < 0
            ? L("functionalAge.compare.younger", years)
            : L("functionalAge.compare.older", years)
    }

    /// 只有一次测量时不画图——两个点才叫趋势，一个点画出来是条平线，
    /// 看着像「没变化」，其实是「还没测第二次」。
    private var trendCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("functionalAge.trend.title"))
                .font(.headline)
                .foregroundStyle(Color.pulseInk)
            if history.count < 2 {
                Text(L("functionalAge.trend.needsSecond"))
                    .font(.subheadline)
                    .foregroundStyle(Color.pulseMuted)
            } else {
                Text(changeSinceLastText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.pulseInk)
                if history.count == 2 {
                    Text(L("functionalAge.trend.earlyEstimate"))
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                }
                Chart {
                    ForEach(history) { point in
                        LineMark(
                            x: .value(L("healthDetail.chartDate"), point.date),
                            y: .value(L("functionalAge.chart.age"), point.estimatedAge),
                            series: .value(
                                L("functionalAge.chart.series"),
                                L("functionalAge.chart.functional")
                            )
                        )
                        .foregroundStyle(Color.pulseMintDark)
                        PointMark(
                            x: .value(L("healthDetail.chartDate"), point.date),
                            y: .value(L("functionalAge.chart.age"), point.estimatedAge)
                        )
                        .foregroundStyle(Color.pulseMintDark)
                        LineMark(
                            x: .value(L("healthDetail.chartDate"), point.date),
                            y: .value(
                                L("functionalAge.chart.age"),
                                Double(point.chronologicalAge)
                            ),
                            series: .value(
                                L("functionalAge.chart.series"),
                                L("functionalAge.chart.chronological")
                            )
                        )
                        .foregroundStyle(Color.pulseMuted)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    }
                }
                // 纵轴从 0 起会把两条线挤成顶上一条缝：差别是几岁，坐标
                // 范围就该是几岁。
                .chartYScale(domain: chartAgeRange)
                .chartLegend(.hidden)
                .frame(height: 160)
                Text(L("functionalAge.chart.caption"))
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
            }

            Divider()

            // 测错一次要能删掉。这里是唯一能看见「历史里到底有哪几条」的地方，
            // 曲线上一个点看不出它是哪天、也删不掉。
            ForEach(history.reversed()) { measurement in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(measurement.date.formatted(date: .abbreviated, time: .omitted))
                            .font(.subheadline)
                            .foregroundStyle(Color.pulseInk)
                        Text(measurementDelta(measurement))
                            .font(.caption)
                            .foregroundStyle(Color.pulseMuted)
                    }
                    Spacer(minLength: 8)
                    Text(
                        L(
                            "functionalAge.history.age",
                            measurement.estimatedAge.formatted(
                                .number.precision(.fractionLength(1))
                            )
                        )
                    )
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.pulseInk)
                    Button {
                        pendingDeletion = measurement
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption)
                            .foregroundStyle(Color.pulseCoralDark)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("functionalAge.history.delete"))
                }
                .padding(.vertical, 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).stroke(Color.pulseLine) }
        .confirmationDialog(
            L("functionalAge.history.deleteConfirm"),
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(L("functionalAge.history.delete"), role: .destructive) {
                if let pendingDeletion {
                    store.removeFunctionalMeasurement(on: pendingDeletion.date)
                }
                pendingDeletion = nil
            }
            Button(L("basics.cancel"), role: .cancel) { pendingDeletion = nil }
        }
    }

    /// 每条记录旁边写它和当天实际年龄差多少——只写年龄看不出好坏。
    private func measurementDelta(_ measurement: FunctionalAgeMeasurement) -> String {
        let delta = measurement.deltaYears
        if abs(delta) < 0.5 {
            return L("functionalAge.compare.onPar")
        }
        let years = abs(delta).formatted(.number.precision(.fractionLength(1)))
        return delta < 0
            ? L("functionalAge.compare.younger", years)
            : L("functionalAge.compare.older", years)
    }

    private var chartAgeRange: ClosedRange<Double> {
        let values = history.flatMap { [$0.estimatedAge, Double($0.chronologicalAge)] }
        let low = values.min() ?? 30
        let high = values.max() ?? 40
        // 两次都一模一样时 low == high，域必须仍是一个有宽度的区间。
        return (low - 2)...(high + 2)
    }

    private var changeSinceLastText: String {
        guard history.count >= 2 else { return "" }
        let latest = history[history.count - 1]
        let previous = history[history.count - 2]
        let days = Calendar.current.dateComponents(
            [.day],
            from: previous.date,
            to: latest.date
        ).day ?? 0
        let delta = latest.estimatedAge - previous.estimatedAge
        if abs(delta) < 0.1 {
            return L("functionalAge.trend.same", days)
        }
        let years = abs(delta).formatted(.number.precision(.fractionLength(1)))
        return delta < 0
            ? L("functionalAge.trend.younger", years, days)
            : L("functionalAge.trend.older", years, days)
    }

    /// 常模按年龄和生理性别分档，这两项没填就没有可比的基准——
    /// 所以这张卡放在测试列表前面，不是设置里。
    private var basicsCard: some View {
        Button {
            showBasicsEditor = true
        } label: {
            VStack(spacing: 0) {
                HStack {
                    Label(L("basics.dob"), systemImage: "calendar")
                    Spacer()
                    Text(
                        store.state.birthDate?.formatted(date: .abbreviated, time: .omitted)
                            ?? L("phenoAge.notSet")
                    )
                    .foregroundStyle(Color.pulseMuted)
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                }
                .padding(16)
                Divider()
                HStack {
                    Label(L("basics.biologicalSex"), systemImage: "person")
                    Spacer()
                    Text(store.state.biologicalSex.title)
                        .foregroundStyle(Color.pulseMuted)
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                }
                .padding(16)
            }
            .foregroundStyle(Color.pulseInk)
            .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).stroke(Color.pulseLine) }
        }
        .buttonStyle(.plain)
    }

    private func testRow(_ test: FunctionalTest) -> some View {
        NavigationLink {
            FunctionalTestDetailView(test: test)
                .environmentObject(store)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(test.title(sitAndRise: sitAndRiseProtocol))
                        .font(.headline)
                        .foregroundStyle(Color.pulseInk)
                    if let value = store.state.functionalAgeInputs[test] {
                        Text(
                            "\(value.formatted(.number.precision(.fractionLength(0...2)))) \(test.unit(sitAndRise: sitAndRiseProtocol))"
                        )
                        .font(.subheadline)
                        .foregroundStyle(Color.pulseMintDark)
                        if let impact = impactText(for: test, value: value) {
                            Text(impact)
                                .font(.caption)
                                .foregroundStyle(Color.pulseMuted)
                        }
                        if let goalText = goalText(for: test, value: value) {
                            Text(goalText)
                                .font(.caption)
                                .foregroundStyle(Color.pulseMuted)
                        }
                    } else {
                        Text(L("functionalAge.addTest"))
                            .font(.caption)
                            .foregroundStyle(Color.pulseMuted)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.pulseMuted)
            }
            .padding(16)
            .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).stroke(Color.pulseLine) }
        }
        .buttonStyle(.plain)
    }

    /// 「这一项把结果推了几岁」。没有出生日期就没有同龄常模，不显示。
    private func impactText(for test: FunctionalTest, value: Double) -> String? {
        guard
            let age = store.state.chronologicalAge(),
            let impact = FunctionalAgeCalculator.impactYears(
                for: test,
                value: value,
                age: age,
                sex: store.state.biologicalSex,
                sitAndRise: sitAndRiseProtocol
            )
        else {
            return nil
        }
        if abs(impact) < 0.1 {
            return L("functionalAge.impact.onPar")
        }
        let years = abs(impact).formatted(.number.precision(.fractionLength(1)))
        return impact > 0
            ? L("functionalAge.impact.older", years)
            : L("functionalAge.impact.younger", years)
    }

    private func goalText(for test: FunctionalTest, value: Double) -> String? {
        guard let goal = store.state.functionalAgeGoals[test], !goal.isEmpty else {
            return nil
        }
        return goal.contains(value)
            ? L(
                "functionalAge.goal.met",
                FunctionalTestDetailView.goalDescription(
                    goal,
                    test: test,
                    sitAndRise: sitAndRiseProtocol
                )
            )
            : L(
                "functionalAge.goal.away",
                FunctionalTestDetailView.goalDescription(
                    goal,
                    test: test,
                    sitAndRise: sitAndRiseProtocol
                )
            )
    }

    private static let faqKeys = [
        "whatIsIt",
        "vsBodyAge",
        "whichTests",
        "canImprove",
    ]

    private func faqRow(_ key: String) -> some View {
        DisclosureGroup {
            Text(L("functionalAge.faq.\(key).answer"))
                .font(.subheadline)
                .foregroundStyle(Color.pulseMuted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)
        } label: {
            Text(L("functionalAge.faq.\(key).question"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.pulseInk)
                .multilineTextAlignment(.leading)
        }
        .tint(Color.pulseMuted)
        .padding(16)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).stroke(Color.pulseLine) }
    }

    private var disclaimerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(L("functionalAge.disclaimerTitle"), systemImage: "exclamationmark.triangle")
                .font(.headline)
            Text(L("functionalAge.method"))
            Text(L("functionalAge.disclaimer"))
                .foregroundStyle(Color.pulseCoralDark)
        }
        .font(.caption)
        .foregroundStyle(Color.pulseMuted)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.pulseSurfaceRaised, in: RoundedRectangle(cornerRadius: 18))
    }
}

/// 单项测试页：录入 / 怎么测 / 参考区间，三个标签一页。
///
/// 参考区间是用户自己填的目标，只做展示——功能年龄用的是人群常模，把个人
/// 目标混进去算出来的就不是年龄了。
struct FunctionalTestDetailView: View {
    @EnvironmentObject private var store: AppStore
    let test: FunctionalTest

    private enum Tab: Hashable {
        case entry
        case howTo
        case range
    }

    @State private var tab: Tab =
        ProcessInfo.processInfo.arguments.contains("--open-functional-demo") ? .howTo : .entry
    @State private var valueText = ""
    @State private var measuredOn = Date()
    @State private var showReactionTrial = false

    private var sitAndRiseProtocol: SitAndRiseProtocol {
        store.state.functionalAgeInputs.sitAndRiseProtocol
    }
    @State private var minimumText = ""
    @State private var maximumText = ""
    @State private var savedNotice: String?

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                Text(L("functionalAge.tab.entry")).tag(Tab.entry)
                Text(L("functionalAge.tab.howTo")).tag(Tab.howTo)
                Text(L("functionalAge.tab.range")).tag(Tab.range)
            }
            .pickerStyle(.segmented)
            .padding(16)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch tab {
                    case .entry: entryTab
                    case .howTo: howToTab
                    case .range: rangeTab
                    }
                    if let savedNotice {
                        Label(savedNotice, systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.pulseMintDark)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
        }
        .background(Color.pulseSoft)
        .navigationTitle(test.title(sitAndRise: sitAndRiseProtocol))
        .navigationBarTitleDisplayMode(.inline)
        .hidesRootTabBar()
        .onAppear(perform: loadCurrentValues)
        .sheet(isPresented: $showReactionTrial) {
            ReactionTimeTrialView { average in
                valueText = average.formatted(.number.precision(.fractionLength(0)))
                store.updateFunctionalTest(test, value: average, on: measuredOn)
                savedNotice = L("functionalAge.saved")
            }
        }
    }

    private var entryTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("functionalAge.entry.prompt", test.unit(sitAndRise: sitAndRiseProtocol)))
                .font(.subheadline)
                .foregroundStyle(Color.pulseMuted)
            // 体前屈够不到脚尖要输负数，decimalPad 没有减号。
            TextField(test.unit(sitAndRise: sitAndRiseProtocol), text: $valueText)
                .keyboardType(.numbersAndPunctuation)
                .padding(14)
                .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).stroke(Color.pulseLine) }

            // 上周做的那次也得能补进来；未来的日期没有意义，直接不给选。
            DatePicker(
                L("functionalAge.entry.date"),
                selection: $measuredOn,
                in: ...Date(),
                displayedComponents: .date
            )
            .font(.subheadline)

            // 下肢那一项两种测法都常见：能坐地起立的人按 10 分制更灵敏，
            // 膝盖或平衡不允许的人用椅子更安全。换测法会清掉已填的数，
            // 所以开关放在录入页最上面，而不是藏进设置里。
            if test == .sitAndRise {
                Picker(
                    L("functionalAge.protocol.picker"),
                    selection: Binding(
                        get: { sitAndRiseProtocol },
                        set: { choice in
                            guard choice != sitAndRiseProtocol else { return }
                            store.updateSitAndRiseProtocol(choice)
                            valueText = ""
                            savedNotice = L("functionalAge.protocol.switched")
                        }
                    )
                ) {
                    ForEach(SitAndRiseProtocol.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                .pickerStyle(.segmented)
            }

            // 七项里唯一手机自己能测准的一项，没理由让用户去别处测完手抄回来。
            if test == .reactionTime {
                Button {
                    showReactionTrial = true
                } label: {
                    Label(L("functionalAge.reaction.start"), systemImage: "bolt.circle")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.bordered)
            }

            // 腰围和身高在「身体测量」里已经填过一次，同一个比值不该再手填
            // 一遍——两处对不上时用户无从判断该信哪个。
            if let source = bodyMeasurementRatio {
                Button {
                    valueText = source.ratio.formatted(.number.precision(.fractionLength(2)))
                } label: {
                    Text(
                        L(
                            "functionalAge.entry.fromBodyMeasurement",
                            source.date.formatted(date: .abbreviated, time: .omitted),
                            source.detail
                        )
                    )
                    .font(.caption)
                    .multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.pulseBlueDark)
            }

            Button(L("basics.save")) {
                store.updateFunctionalTest(test, value: parsed(valueText), on: measuredOn)
                savedNotice = L("functionalAge.saved")
            }
            .buttonStyle(.borderedProminent)
            .disabled(parsed(valueText) == nil)

            if store.state.functionalAgeInputs[test] != nil {
                Button(L("phenoAge.clear"), role: .destructive) {
                    store.updateFunctionalTest(test, value: nil)
                    valueText = ""
                    savedNotice = L("functionalAge.cleared")
                }
                .font(.subheadline)
            }
        }
    }

    private var howToTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            FunctionalTestDemoView(test: test)
            Text(test.instructions(sitAndRise: sitAndRiseProtocol))
                .font(.subheadline)
                .foregroundStyle(Color.pulseInk)
                .fixedSize(horizontal: false, vertical: true)
            Text(L("functionalAge.howTo.consistency"))
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).stroke(Color.pulseLine) }
    }

    private var rangeTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("functionalAge.range.prompt"))
                .font(.subheadline)
                .foregroundStyle(Color.pulseMuted)
            TextField(L("functionalAge.range.minimum"), text: $minimumText)
                .keyboardType(.numbersAndPunctuation)
                .padding(14)
                .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).stroke(Color.pulseLine) }
            TextField(L("functionalAge.range.maximum"), text: $maximumText)
                .keyboardType(.numbersAndPunctuation)
                .padding(14)
                .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).stroke(Color.pulseLine) }
            Button(L("basics.save")) {
                store.updateFunctionalTestGoal(
                    test,
                    goal: FunctionalTestGoal(
                        minimum: parsed(minimumText),
                        maximum: parsed(maximumText)
                    )
                )
                savedNotice = L("functionalAge.saved")
            }
            .buttonStyle(.borderedProminent)

            if let norm = normText {
                Text(norm)
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
                    .fixedSize(horizontal: false, vertical: true)
                // 参照是查表来的还是近似量级，逐项说清楚——七项里现在只有
                // 两项有真出处，含糊带过等于把另外五项也说成有出处。
                Text(
                    FunctionalAgeCalculator.normSource(
                        for: test,
                        sitAndRise: sitAndRiseProtocol
                    )
                )
                    .font(.caption2)
                    .foregroundStyle(Color.pulseMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(L("functionalAge.range.note"))
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// 参考区间那一页顺带给出同龄常模——用户要自己定目标，总得先知道
    /// 同龄人大概在哪。
    private var normText: String? {
        guard let age = store.state.chronologicalAge() else { return nil }
        let norm = FunctionalAgeCalculator.norm(
            for: test,
            age: age,
            sex: store.state.biologicalSex,
            sitAndRise: sitAndRiseProtocol
        )
        // 腰高比比的是健康阈值，不是同龄人；两者说反了会把「刚过线」
        // 读成「比同龄人好」。
        return L(
            test == .waistToHeightRatio
                ? "functionalAge.range.threshold"
                : "functionalAge.range.norm",
            // 常模只给一位小数（腰高比两位）：查表插值出来的 49.54 kg
            // 是假精确，人测不到那个精度。
            norm.mean.formatted(
                .number.precision(
                    .fractionLength(test == .waistToHeightRatio ? 2...2 : 0...1)
                )
            ),
            test.unit(sitAndRise: sitAndRiseProtocol)
        )
    }

    private func parsed(_ text: String) -> Double? {
        Double(
            text.replacingOccurrences(of: ",", with: ".")
                .trimmingCharacters(in: .whitespaces)
        )
        .flatMap { test.accepts($0) ? $0 : nil }
    }

    /// 最近一次带腰围和身高的身体测量。只给腰高比那一项用。
    private var bodyMeasurementRatio: (ratio: Double, date: Date, detail: String)? {
        guard test == .waistToHeightRatio else { return nil }
        guard
            let measurement = store.state.bodyMeasurements.last(where: {
                $0.waistToHeightRatio != nil
            }),
            let ratio = measurement.waistToHeightRatio,
            let waist = measurement.waistCentimeters,
            let height = measurement.heightCentimeters
        else {
            return nil
        }
        return (
            ratio,
            measurement.timestamp,
            "\(waist.formatted(.number.precision(.fractionLength(0...1)))) cm / "
                + "\(height.formatted(.number.precision(.fractionLength(0...1)))) cm"
        )
    }

    private func loadCurrentValues() {
        // 已经手填过就不动它：预填只在空着的时候发生，不静默改写用户填的数。
        if let value = store.state.functionalAgeInputs[test] {
            valueText = value.formatted()
        } else if let source = bodyMeasurementRatio {
            valueText = source.ratio.formatted(.number.precision(.fractionLength(2)))
        } else {
            valueText = ""
        }
        let goal = store.state.functionalAgeGoals[test]
        minimumText = goal?.minimum?.formatted() ?? ""
        maximumText = goal?.maximum?.formatted() ?? ""
    }

    static func goalDescription(
        _ goal: FunctionalTestGoal,
        test: FunctionalTest,
        sitAndRise protocolChoice: SitAndRiseProtocol = .sitAndRise
    ) -> String {
        let minimum = goal.minimum?.formatted(.number.precision(.fractionLength(0...2)))
        let maximum = goal.maximum?.formatted(.number.precision(.fractionLength(0...2)))
        let unit = test.unit(sitAndRise: protocolChoice)
        return switch (minimum, maximum) {
        case let (min?, max?): "\(min)–\(max) \(unit)"
        case let (min?, nil): "≥ \(min) \(unit)"
        case let (nil, max?): "≤ \(max) \(unit)"
        default: ""
        }
    }
}

/// App 内的反应时间测试：等变色 → 点一下 → 五轮 → 直接写回那一项。
///
/// 计时用 `Date` 的绝对时间差，不数帧：变色是 SwiftUI 的状态更新，用户看到
/// 它和我们记下时刻之间隔着一次渲染，误差在十几毫秒量级且对每一轮一致；
/// 用帧计数反而会把掉帧算进反应里。
private struct ReactionTimeTrialView: View {
    @Environment(\.dismiss) private var dismiss
    let onFinish: (Double) -> Void

    private enum Phase: Equatable {
        case idle          // 等着开始这一轮
        case waiting       // 随机延迟中，点了就是抢跳
        case go(Date)      // 已变色，记下变色时刻
        case falseStart
        case done
    }

    @State private var phase: Phase = .idle
    @State private var attempts: [Double] = []
    @State private var pendingGo: Task<Void, Never>?

    private var completed: Int { attempts.count }

    var body: some View {
        NavigationStack {
            ZStack {
                background.ignoresSafeArea()
                VStack(spacing: 18) {
                    Text(headline)
                        .font(.title2.weight(.bold))
                        .multilineTextAlignment(.center)
                    Text(detail)
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Color.pulseMuted)
                    if phase == .done {
                        Text(
                            L(
                                "functionalAge.reaction.progress",
                                completed,
                                ReactionTimeTrial.requiredAttempts
                            )
                        )
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                    }
                }
                .padding(28)
            }
            .contentShape(Rectangle())
            .onTapGesture { handleTap() }
            .navigationTitle(L("functionalAge.test.reactionTime"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("basics.cancel")) {
                        pendingGo?.cancel()
                        dismiss()
                    }
                }
            }
            .onDisappear { pendingGo?.cancel() }
        }
    }

    private var background: Color {
        switch phase {
        case .go: Color.pulseMintSoft
        case .falseStart: Color.pulseCoralSoft
        default: Color.pulseSoft
        }
    }

    private var headline: String {
        switch phase {
        case .idle:
            completed == 0
                ? L("functionalAge.reaction.tapToStart")
                : L(
                    "functionalAge.reaction.progress",
                    completed,
                    ReactionTimeTrial.requiredAttempts
                )
        case .waiting: L("functionalAge.reaction.wait")
        case .go: L("functionalAge.reaction.now")
        case .falseStart: L("functionalAge.reaction.tooEarly")
        case .done: resultHeadline
        }
    }

    private var detail: String {
        switch phase {
        case .done: L("functionalAge.reaction.doneDetail")
        case .falseStart: L("functionalAge.reaction.tooEarlyDetail")
        default: L("functionalAge.reaction.instructions")
        }
    }

    private var resultHeadline: String {
        guard let average = ReactionTimeTrial.average(milliseconds: attempts) else {
            return L("functionalAge.reaction.notEnough")
        }
        return L("functionalAge.reaction.result", Int(average.rounded()))
    }

    private func handleTap() {
        switch phase {
        case .idle:
            startRound()
        case .waiting:
            // 抢跳：这一次不计入，但也不整轮作废——重来这一次就行。
            pendingGo?.cancel()
            phase = .falseStart
        case .go(let shownAt):
            attempts.append(Date().timeIntervalSince(shownAt) * 1000)
            phase = completed >= ReactionTimeTrial.requiredAttempts ? .done : .idle
        case .falseStart:
            startRound()
        case .done:
            if let average = ReactionTimeTrial.average(milliseconds: attempts) {
                onFinish(average)
                dismiss()
            } else {
                // 有效次数不够就整轮重来，而不是硬凑一个数出来。
                attempts = []
                phase = .idle
            }
        }
    }

    private func startRound() {
        phase = .waiting
        pendingGo?.cancel()
        pendingGo = Task {
            // 1–4 秒随机：固定间隔几轮之后就能被预判，测的就不再是反应了。
            let delay = Double.random(in: 1...4)
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await MainActor.run { phase = .go(Date()) }
        }
    }
}

/// 血检指标和体能测试共用同一个录入面板：都是「一个标题、一个单位、
/// 一个数」。差别只在合法值的判定（体前屈可以是负数）和脚注文案。
/// 数值输入弹窗。体能测试与 PhenoAge 血液指标共用一个——两边都是
/// 「一个数 + 一个单位 + 一句口径提醒」，没必要两份。
struct MeasurementEditor: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let unit: String
    let footer: String
    let accepts: (Double) -> Bool
    let value: Double?
    let onSave: (Double?) -> Void
    @State private var text: String

    init(
        title: String,
        unit: String,
        footer: String,
        accepts: @escaping (Double) -> Bool = { $0.isFinite && $0 > 0 },
        value: Double?,
        onSave: @escaping (Double?) -> Void
    ) {
        self.title = title
        self.unit = unit
        self.footer = footer
        self.accepts = accepts
        self.value = value
        self.onSave = onSave
        _text = State(initialValue: value?.formatted() ?? "")
    }

    private var parsedValue: Double? {
        Double(text.replacingOccurrences(of: ",", with: "."))
            .flatMap { accepts($0) ? $0 : nil }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    // 体前屈够不到脚尖要输负数，decimalPad 没有减号。
                    TextField(unit, text: $text)
                        .keyboardType(.numbersAndPunctuation)
                } header: {
                    Text(title)
                } footer: {
                    Text(footer)
                }
                if value != nil {
                    Button(L("phenoAge.clear"), role: .destructive) {
                        onSave(nil)
                        dismiss()
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("basics.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("basics.save")) {
                        onSave(parsedValue)
                        dismiss()
                    }
                    .disabled(parsedValue == nil)
                }
            }
        }
    }
}

private struct FunctionalTestDemoView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let test: FunctionalTest

    private var frames: (String, String) {
        switch test {
        case .pushups: ("FunctionalPushupsStart", "FunctionalPushupsEnd")
        case .gripStrength: ("FunctionalGripStart", "FunctionalGripEnd")
        case .reactionTime: ("FunctionalReactionStart", "FunctionalReactionEnd")
        case .oneLegStand: ("FunctionalOneLegStart", "FunctionalOneLegEnd")
        case .sitAndRise: ("FunctionalSitRiseStart", "FunctionalSitRiseEnd")
        case .sitAndReach: ("FunctionalSitReachStart", "FunctionalSitReachEnd")
        case .waistToHeightRatio: ("FunctionalWaistStart", "FunctionalWaistEnd")
        }
    }

    var body: some View {
        SwiftUI.TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { timeline in
            let elapsed = timeline.date.timeIntervalSinceReferenceDate
            let phase = reduceMotion ? 0 : (sin(elapsed * .pi / 1.4) + 1) / 2
            ZStack {
                demoImage(frames.0).opacity(1 - phase)
                demoImage(frames.1).opacity(phase)
            }
        }
        .frame(height: 160)
        .frame(maxWidth: .infinity)
        .background(Color.pulseMintSoft, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(L("functionalAge.demo")): \(test.title)")
    }

    private func demoImage(_ name: String) -> some View {
        Image(name)
            .resizable()
            .scaledToFit()
            .padding(8)
    }
}

struct BiomarkersView: View {
    @EnvironmentObject private var store: AppStore

    private var readings: [VitalReading] {
        VitalSignsBoard.readings(from: store.state)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                MockAccountInlineNotice()

                Button {
                    store.openExistingMedicalReport()
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "doc.text.viewfinder")
                            .font(.title3)
                            .foregroundStyle(Color.pulseMintDark)
                            .frame(width: 42, height: 42)
                            .background(Color.pulseMintSoft, in: Circle())
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L("healthDetail.importExistingReport"))
                                .font(.headline)
                                .foregroundStyle(Color.pulseInk)
                            Text(L("healthDetail.importExistingReportDetail"))
                                .font(.caption)
                                .foregroundStyle(Color.pulseMuted)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .foregroundStyle(Color.pulseMuted)
                    }
                    .padding(16)
                    .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
                    .overlay { RoundedRectangle(cornerRadius: 18).stroke(Color.pulseLine) }
                }
                .buttonStyle(.plain)
                .accessibilityHint(L("healthDetail.importExistingReportHint"))

                // 这一页只放没有 Apple Watch 也读得到的指标：静息心率、
                // HRV、呼吸率都能由 Fitbit 经 Google Health 供上。
                Text(L("healthDetail.todayReadings")).font(.title2.bold())
                if readings.contains(where: \.isAvailable) {
                    VStack(spacing: 10) {
                        ForEach(readings) { reading in
                            VitalReadingRow(reading: reading)
                        }
                    }
                } else {
                    HistoryEmptyState(
                        title: L("healthDetail.readingsEmptyTitle"),
                        detail: L("healthDetail.readingsEmptyDetail"),
                        symbol: "waveform.path.ecg"
                    )
                    .historyCard()
                }

                NavigationLink {
                    BodyAgeDetailView()
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "figure.arms.open")
                            .font(.title3)
                            .foregroundStyle(Color.pulseBlueDark)
                            .frame(width: 42, height: 42)
                            .background(Color.pulseBlueSoft, in: Circle())
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L("healthDetail.bodyAge"))
                                .font(.headline)
                                .foregroundStyle(Color.pulseInk)
                            Text(L("healthDetail.bodyAgeSubtitle"))
                                .font(.caption)
                                .foregroundStyle(Color.pulseMuted)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .foregroundStyle(Color.pulseMuted)
                    }
                    .padding(16)
                    .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
                    .overlay { RoundedRectangle(cornerRadius: 18).stroke(Color.pulseLine) }
                }
                .buttonStyle(.plain)
                .accessibilityHint(L("healthDetail.bodyAgeHint"))
            }
            .padding(20)
        }
        .background(Color.pulseSoft)
        .navigationTitle(L("healthDetail.vitalsTitle"))
        .navigationBarTitleDisplayMode(.inline)
        .hidesRootTabBar()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    BodyHistoryView()
                } label: {
                    Label(L("healthDetail.history"), systemImage: "clock.arrow.circlepath")
                }
            }
        }
    }

}

/// 一行生理读数。没有值的行照样显示，但把「为什么没有」写在原位——
/// 直接隐藏会让用户以为 App 根本不读这一项，从而去反复检查授权。
struct VitalReadingRow: View {
    let reading: VitalReading

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(reading.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.pulseInk)
                // 这一行是什么、能做什么，就在名字旁边点开——这一页每行
                // 一个指标，逐行铺开完整释义会把读数本身淹掉。
                if let topic = reading.explainerTopic {
                    MetricInfoButton(topic: topic)
                }
                Spacer()
                Text(reading.displayValue)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(
                        reading.isAvailable ? Color.pulseInk : Color.pulseMuted
                    )
            }
            HStack(spacing: 8) {
                Text(reading.source)
                    .font(.caption2)
                    .foregroundStyle(Color.pulseMuted)
                if let observedAt = reading.observedAt {
                    Text(observedAt.pulseFormatted(date: .abbreviated, time: .omitted))
                        .font(.caption2)
                        .foregroundStyle(Color.pulseMuted)
                }
                if let trend = reading.trend {
                    Text(trend.summary)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(trendColor(trend.direction))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            trendColor(trend.direction).opacity(0.12),
                            in: Capsule()
                        )
                }
            }
            Text(reading.note)
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).stroke(Color.pulseLine) }
    }

    // 偏离基线本身不分好坏——HRV 低和呼吸率高都值得留意，但这里不做
    // 健康判断，只用中性的强调色标出「和平时不一样」。
    private func trendColor(_ direction: VitalTrend.Direction) -> Color {
        switch direction {
        case .steady: Color.pulseMuted
        case .above, .below: Color.pulseBlueDark
        }
    }
}

// 「只显示真实数据」是全 App 的承诺，ContentView 顶部横幅已经声明过，
// 每个详情页再复述一遍是零信息。徽标只回答它独有的那个问题——
// 这一页的数字从哪台设备、哪条链路来。盾牌图标继续区分设备读数与手动补记。
private func sourceBadge(_ live: Bool, text: String) -> some View {
    Label(text, systemImage: live ? "checkmark.shield.fill" : "info.circle")
        .font(.caption.weight(.semibold))
        .foregroundStyle(live ? Color.pulseMintDark : Color.pulseMuted)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            live ? Color.pulseMintSoft : Color.pulseSurfaceRaised,
            in: Capsule()
        )
}

/// Same "9时15分" shape the home cards and the sleep trend use — the detail
/// page used to render the identical value as "9 小时 15 分".
private func minutes(_ value: Int) -> String {
    if value < 60 {
        return L("healthDetail.durationMinutes", "\(value)")
    }
    let remainder = value % 60
    return remainder == 0
        ? L("healthDetail.durationHours", "\(value / 60)")
        : L("healthDetail.durationHoursMinutes", "\(value / 60)", "\(remainder)")
}


extension VitalReading {
    /// 这一行对应哪份释义。只映射真的写了释义的那几项；呼吸率、血氧等
    /// 目前没有 topic，宁可不给问号，也不要点开一页空的。
    var explainerTopic: MetricTopic? {
        switch id {
        case "hrv": .hrv
        case "resting-heart-rate": .restingHeartRate
        default: nil
        }
    }
}
