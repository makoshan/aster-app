import Foundation

/// Turns raw Google Health metric readings into honest narrative copy.
///
/// Every sentence describes the latest synced reading only. Because the app
/// has no historical baseline yet, the copy never claims a trend ("较昨日"、
/// "持续上升") — at most it compares a single value against widely published
/// reference ranges, and always in lifestyle (non-diagnostic) language.
///
/// 句子按当前界面语言现算，不缓存：这些文案会跟着语言切换实时重画。占位符
/// 一律用带序号的 `%1$@`，中英文语序不同，译文要能把数值挪到别的位置。
public enum HealthNarrative {
    public enum Tone: Sendable, Equatable {
        /// The single reading sits inside a commonly published range.
        case inRange
        /// A plain statement with no range to compare against.
        case neutral
        /// The single reading is outside a common range and worth a look.
        case attention
    }

    public struct Assessment: Sendable, Equatable {
        public let tone: Tone
        /// Full sentence shown next to the metric.
        public let text: String
        /// Metric title used when the category lead names this metric.
        public let mentionTitle: String

        public init(tone: Tone, text: String, mentionTitle: String) {
            self.tone = tone
            self.text = text
            self.mentionTitle = mentionTitle
        }

        /// Short chip shown next to the reading. The row already prints the
        /// value, so a full sentence restating it adds no information — the
        /// verdict carries the signal and `text` stays for the expanded view.
        public var verdict: String? {
            switch tone {
            case .inRange: L("narrative.verdict.inRange")
            case .attention: L("narrative.verdict.attention")
            case .neutral: nil
            }
        }
    }

    public struct CategoryDigest: Identifiable, Sendable, Equatable {
        /// 分组身份，不是显示名。用标题当 id 的话，切一次语言 SwiftUI 就认为
        /// 每张卡都是新的，整屏重建、动画全断。
        public let id: String
        public let title: String
        /// One or two sentences summarising the category in plain language.
        public let lead: String
        public let metrics: [GoogleHealthMetricSummary]

        public init(
            id: String,
            title: String,
            lead: String,
            metrics: [GoogleHealthMetricSummary]
        ) {
            self.id = id
            self.title = title
            self.lead = lead
            self.metrics = metrics
        }
    }

    /// Shown once under the narrative section so nobody mistakes single
    /// readings for trends.
    public static var snapshotDisclaimer: String {
        L("narrative.snapshotDisclaimer")
    }

    // MARK: - Per-metric interpretation

    /// Interprets one reading. `context` is the full metric list, used for
    /// cross-metric copy such as BMI (weight + height).
    public static func assessment(
        for metric: GoogleHealthMetricSummary,
        context: [GoogleHealthMetricSummary] = []
    ) -> Assessment {
        let value = metric.formattedValue ?? "—"
        let number = metric.numericValue

        func make(_ tone: Tone, _ text: String) -> Assessment {
            Assessment(tone: tone, text: text, mentionTitle: metric.displayTitle)
        }

        func text(_ key: String, _ tone: Tone) -> Assessment {
            make(tone, L(key, value))
        }

        switch metric.id {
        // 活动与体能
        case "steps":
            guard let steps = number else { return text("narrative.steps.plain", .neutral) }
            if steps >= 8_000 {
                return text("narrative.steps.reached", .inRange)
            }
            if steps >= 5_000 {
                return text("narrative.steps.close", .neutral)
            }
            return text("narrative.steps.low", .neutral)
        case "distance":
            return text("narrative.distance", .neutral)
        case "active-energy-burned":
            return text("narrative.activeEnergy", .neutral)
        case "total-calories":
            return text("narrative.totalCalories", .neutral)
        case "active-minutes":
            guard let minutes = number else { return text("narrative.activeMinutes.plain", .neutral) }
            if minutes >= 30 {
                return text("narrative.activeMinutes.reached", .inRange)
            }
            return text("narrative.activeMinutes.short", .neutral)
        case "active-zone-minutes":
            return text("narrative.activeZoneMinutes", .neutral)
        case "activity-level":
            return text("narrative.activityLevel", .neutral)
        case "floors":
            return text("narrative.floors", .neutral)
        case "exercise":
            return text("narrative.exercise", .neutral)
        case "sedentary-period":
            guard let periods = number, periods > 0 else {
                return make(.inRange, L("narrative.sedentary.none"))
            }
            return text("narrative.sedentary.some", .neutral)
        case "vo2-max", "daily-vo2-max", "run-vo2-max":
            guard let vo2 = number else { return text("narrative.vo2.plain", .neutral) }
            if vo2 >= 40 {
                return text("narrative.vo2.good", .inRange)
            }
            if vo2 >= 30 {
                return text("narrative.vo2.common", .neutral)
            }
            return text("narrative.vo2.low", .attention)
        case "time-in-heart-rate-zone":
            return text("narrative.timeInZone", .neutral)
        case "calories-in-heart-rate-zone":
            return text("narrative.caloriesInZone", .neutral)
        case "swim-lengths-data":
            return text("narrative.swim", .neutral)
        case "altitude":
            return text("narrative.altitude", .neutral)

        // 健康指标
        case "oxygen-saturation", "daily-oxygen-saturation":
            guard let spo2 = number else { return text("narrative.spo2.plain", .neutral) }
            if spo2 >= 95 {
                return text("narrative.spo2.inRange", .inRange)
            }
            if spo2 >= 90 {
                return text("narrative.spo2.slightlyLow", .attention)
            }
            return text("narrative.spo2.low", .attention)
        case "daily-respiratory-rate", "respiratory-rate-sleep-summary":
            guard let rate = number else { return text("narrative.respiratory.plain", .neutral) }
            if rate >= 12 && rate <= 20 {
                return text("narrative.respiratory.inRange", .inRange)
            }
            return text("narrative.respiratory.outOfRange", .attention)
        case "blood-glucose":
            guard let glucose = number else { return text("narrative.glucose.plain", .neutral) }
            if glucose >= 3.9 && glucose <= 6.1 {
                return text("narrative.glucose.inRange", .inRange)
            }
            if glucose > 6.1 {
                return text("narrative.glucose.high", .attention)
            }
            return text("narrative.glucose.low", .attention)
        case "body-fat":
            guard let fat = number else { return text("narrative.bodyFat.plain", .neutral) }
            if fat >= 10 && fat <= 32 {
                return text("narrative.bodyFat.inRange", .inRange)
            }
            return text("narrative.bodyFat.outOfRange", .neutral)
        case "heart-rate":
            guard let rate = number else { return text("narrative.heartRate.plain", .neutral) }
            if rate >= 60 && rate <= 100 {
                return text("narrative.heartRate.inRange", .inRange)
            }
            if rate < 60 {
                return text("narrative.heartRate.slow", .neutral)
            }
            return text("narrative.heartRate.fast", .neutral)
        case "daily-resting-heart-rate":
            guard let rate = number else { return text("narrative.restingHeartRate.plain", .neutral) }
            if rate < 60 {
                return text("narrative.restingHeartRate.low", .inRange)
            }
            if rate <= 75 {
                return text("narrative.restingHeartRate.inRange", .inRange)
            }
            return text("narrative.restingHeartRate.high", .attention)
        case "heart-rate-variability", "daily-heart-rate-variability":
            return text("narrative.hrv", .neutral)
        case "daily-heart-rate-zones":
            return text("narrative.heartRateZones", .neutral)
        case "height":
            return text("narrative.height", .neutral)
        case "weight":
            if let bmi = bodyMassIndex(in: context) {
                let bmiText = bmi.formatted(
                    .number.precision(.fractionLength(1))
                        .locale(LocalizationStore.shared.locale)
                )
                if bmi >= 18.5 && bmi < 24 {
                    return make(.inRange, L("narrative.weight.bmiInRange", value, bmiText))
                }
                if bmi < 18.5 {
                    return make(.neutral, L("narrative.weight.bmiLow", value, bmiText))
                }
                return make(.neutral, L("narrative.weight.bmiHigh", value, bmiText))
            }
            return text("narrative.weight.plain", .neutral)

        // 睡眠
        case "sleep":
            guard let minutes = number else { return text("narrative.sleep.plain", .neutral) }
            if minutes >= 420 && minutes <= 540 {
                return text("narrative.sleep.inRange", .inRange)
            }
            if minutes < 420 {
                return text("narrative.sleep.short", .neutral)
            }
            return text("narrative.sleep.long", .neutral)

        // 营养
        case "hydration-log":
            guard let ml = number else { return text("narrative.hydration.plain", .neutral) }
            if ml >= 1_500 {
                return text("narrative.hydration.good", .inRange)
            }
            return text("narrative.hydration.low", .neutral)
        case "nutrition-log":
            return text("narrative.nutrition", .neutral)
        case "food":
            return text("narrative.foodLibrary", .neutral)
        case "food-measurement-unit":
            return text("narrative.foodUnits", .neutral)

        // 敏感健康数据
        case "electrocardiogram":
            // 「窦性」是 Fitbit 原样回传的结果文本，不是我们自己的文案，所以
            // 判断留在中文上；英文账号回传的是 "Normal sinus rhythm"。
            if value.contains("窦性") || value.localizedCaseInsensitiveContains("sinus") {
                return make(.inRange, L("narrative.ecg.sinus"))
            }
            return text("narrative.ecg.other", .neutral)
        case "irregular-rhythm-notification":
            if let count = number, count > 0 {
                return text("narrative.irregularRhythm.some", .attention)
            }
            return make(.inRange, L("narrative.irregularRhythm.none"))

        default:
            return text("narrative.default", .neutral)
        }
    }

    // MARK: - Category digests

    /// Groups available readings by category and writes a lead sentence for
    /// each group, so the home screen reads as prose instead of a bare grid.
    public static func digests(
        from metrics: [GoogleHealthMetricSummary]
    ) -> [CategoryDigest] {
        let available = metrics.filter(\.isAvailable)
        guard !available.isEmpty else { return [] }

        // 按分组身份分组，不是按分组的显示名。按显示名分的话，同一批读数在
        // 中英文下会分出不同的组。
        let grouped = Dictionary(grouping: available, by: \.categoryKind)
        let knownOrder = GoogleHealthCategory.displayOrder
        let sortedCategories = grouped.keys.sorted { lhs, rhs in
            let lhsIndex = knownOrder.firstIndex(of: lhs) ?? knownOrder.count
            let rhsIndex = knownOrder.firstIndex(of: rhs) ?? knownOrder.count
            if lhsIndex != rhsIndex { return lhsIndex < rhsIndex }
            return lhs.rawValue < rhs.rawValue
        }

        return sortedCategories.compactMap { category in
            guard let members = grouped[category], !members.isEmpty else { return nil }
            // Readings with an actual number lead the card; rows the user's
            // hardware cannot produce sink into the collapsed tail instead of
            // occupying the first screen.
            let ordered = members.enumerated().sorted { lhs, rhs in
                let lhsHasValue = lhs.element.hasConcreteValue
                let rhsHasValue = rhs.element.hasConcreteValue
                if lhsHasValue != rhsHasValue { return lhsHasValue }
                return lhs.offset < rhs.offset
            }.map(\.element)
            return CategoryDigest(
                id: category.rawValue,
                title: category.title,
                lead: lead(for: category, metrics: members, context: available),
                metrics: ordered
            )
        }
    }

    /// 分组标题旁那枚小标签。
    ///
    /// 过去只要没有 `.attention` 就写「N 项都在常见范围内」，于是「活动消耗
    /// 1 千卡」「活动分钟 1 分钟」这种压根没有参考范围可比的读数，也被盖上了
    /// 绿色的「常见范围内」（走查 P1-3）。没被判为异常 ≠ 比过范围且正常，
    /// 所以这里只把真正 `.inRange` 的项算进去。
    public struct RangeSummary: Sendable, Equatable {
        /// 徽章的语义分量。「这组没有通用参考范围」是一句中性说明，
        /// 不是"一切正常"的好消息——用绿色说它等于借了 Success 的语气。
        public enum Tone: Sendable, Equatable {
            case attention
            case normal
            case neutral
        }

        public let text: String
        public let tone: Tone

        public var needsAttention: Bool { tone == .attention }

        public init(text: String, tone: Tone) {
            self.text = text
            self.tone = tone
        }

        public init(text: String, needsAttention: Bool) {
            self.init(text: text, tone: needsAttention ? .attention : .normal)
        }
    }

    public static func rangeSummary(
        for metrics: [GoogleHealthMetricSummary],
        context: [GoogleHealthMetricSummary] = []
    ) -> RangeSummary? {
        guard !metrics.isEmpty else { return nil }
        let tones = metrics.map { assessment(for: $0, context: context).tone }
        let attention = tones.filter { $0 == .attention }.count
        let inRange = tones.filter { $0 == .inRange }.count

        if attention > 0 {
            return RangeSummary(
                text: L("narrative.range.attention", attention),
                needsAttention: true
            )
        }
        if inRange == metrics.count {
            return RangeSummary(text: L("narrative.range.allInRange", inRange), needsAttention: false)
        }
        if inRange > 0 {
            return RangeSummary(
                text: L("narrative.range.someInRange", inRange, metrics.count),
                needsAttention: false
            )
        }
        return RangeSummary(text: L("narrative.range.noReference"), tone: .neutral)
    }

    private static func lead(
        for category: GoogleHealthCategory,
        metrics: [GoogleHealthMetricSummary],
        context: [GoogleHealthMetricSummary]
    ) -> String {
        let assessments = metrics.map { assessment(for: $0, context: context) }
        let attention = assessments.filter { $0.tone == .attention }
        let inRange = assessments.filter { $0.tone == .inRange }

        switch category {
        case .vitals:
            var sentences: [String] = []
            if attention.isEmpty {
                if inRange.count >= 2 {
                    sentences.append(
                        L("narrative.lead.vitals.steady", listTitles(inRange.prefix(3).map(\.mentionTitle)))
                    )
                } else {
                    sentences.append(L("narrative.lead.vitals.nothingToFlag"))
                }
            } else {
                sentences.append(
                    L("narrative.lead.vitals.attention", listTitles(attention.map(\.mentionTitle)))
                )
            }
            if let bmi = bodyMassIndex(in: context) {
                let bmiText = bmi.formatted(
                    .number.precision(.fractionLength(1))
                        .locale(LocalizationStore.shared.locale)
                )
                if bmi >= 18.5 && bmi < 24 {
                    sentences.append(L("narrative.lead.vitals.bmi", bmiText))
                }
            }
            return sentences.joined(separator: L("narrative.sentenceJoiner"))
        case .activity:
            var fragments: [String] = []
            if let steps = metrics.first(where: { $0.id == "steps" })?.formattedValue {
                fragments.append(L("narrative.lead.activity.steps", steps))
            }
            if let minutes = metrics.first(where: { $0.id == "active-minutes" })?.formattedValue {
                fragments.append(L("narrative.lead.activity.minutes", minutes))
            }
            if let energy = metrics.first(where: { $0.id == "active-energy-burned" })?.formattedValue {
                fragments.append(L("narrative.lead.activity.energy", energy))
            }
            if fragments.isEmpty {
                if let first = metrics.first {
                    return L(
                        "narrative.lead.activity.latestOnly",
                        first.displayTitle,
                        first.formattedValue ?? ""
                    )
                }
                return L("narrative.lead.activity.syncedOnly")
            }
            return L("narrative.lead.activity.summary", listFragments(fragments))
        case .sleep:
            if let sleep = metrics.first(where: { $0.id == "sleep" }) {
                return assessment(for: sleep, context: context).text
            }
            return L("narrative.lead.sleep.syncedOnly")
        case .nutrition:
            var fragments: [String] = []
            if let water = metrics.first(where: { $0.id == "hydration-log" })?.formattedValue {
                fragments.append(L("narrative.lead.nutrition.water", water))
            }
            if let intake = metrics.first(where: { $0.id == "nutrition-log" })?.formattedValue {
                fragments.append(L("narrative.lead.nutrition.intake", intake))
            }
            if fragments.isEmpty {
                return L("narrative.lead.nutrition.syncedOnly")
            }
            return L("narrative.lead.nutrition.summary", listFragments(fragments))
        case .sensitive:
            if attention.isEmpty {
                return L("narrative.lead.sensitive.clear")
            }
            return L("narrative.lead.sensitive.attention", listTitles(attention.map(\.mentionTitle)))
        case .other:
            return L("narrative.lead.other", category.title)
        }
    }

    /// 顿号是中文特有的并列符号，英文得用逗号加 and。分隔符本身也是要翻的。
    private static func listTitles(_ titles: [String]) -> String {
        titles.joined(separator: L("narrative.listSeparator"))
    }

    private static func listFragments(_ fragments: [String]) -> String {
        fragments.joined(separator: L("narrative.listSeparator"))
    }

    /// BMI from a weight reading in kilograms and a height reading in
    /// centimetres, when both exist in the synced list.
    public static func bodyMassIndex(
        in metrics: [GoogleHealthMetricSummary]
    ) -> Double? {
        guard
            let weight = metrics.first(where: { $0.id == "weight" })?.numericValue,
            let heightCm = metrics.first(where: { $0.id == "height" })?.numericValue,
            weight > 0, heightCm > 0
        else { return nil }
        let heightM = heightCm / 100
        return weight / (heightM * heightM)
    }

    // MARK: - Coverage footnote

    /// One friendly sentence about what didn't come through this sync, instead
    /// of a "X 项失败 · Y 项需授权" stat line. Returns nil when everything
    /// mapped cleanly.
    public static func coverageFootnote(for coverage: GoogleHealthCoverage) -> String? {
        var parts: [String] = []
        if coverage.emptyTypes > 0 {
            parts.append(L("narrative.coverage.empty", coverage.emptyTypes))
        }
        if coverage.failedTypes > 0 {
            parts.append(L("narrative.coverage.failed", coverage.failedTypes))
        }
        if coverage.permissionRequiredTypes > 0 {
            parts.append(L("narrative.coverage.permission", coverage.permissionRequiredTypes))
        }
        guard !parts.isEmpty else { return nil }
        return L("narrative.coverage.footnote", listFragments(parts))
    }
}
