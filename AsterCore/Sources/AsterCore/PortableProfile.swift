import Foundation

/// 可以离开本机的那部分状态：全部由用户自己录入，没有一项是 HealthKit 派生的。
///
/// 存在的理由是合规而不是隐私。Apple Developer Program License Agreement
/// 禁止把 HealthKit 采集的数据存进 iCloud，而 `AsterState` 里混着大量
/// HealthKit 派生指标（`healthHistory`、`healthDetails`、`metrics`、
/// `recovery`、`workouts`…）。所以出本机的东西必须是**白名单**：
/// 只有在这个结构里列出来的字段才走云同步和跨设备导入。
///
/// 白名单而不是黑名单，是因为两种错误的代价不对称——漏掉一个排除项是
/// 合规事故，漏掉一个纳入项只是少同步一样东西，用户还能自己再填一次。
/// 往 `AsterState` 加字段时，除非它确实是手输的，否则什么都不用做。
///
/// 刻意不含的字段：
///
/// - `birthDate`：可能是用户手填的，也可能是 `SystemDataServices`
///   从 Apple 健康读回来的（见 `AppStore` 刷新逻辑：本机为 nil 时用
///   HealthKit 的值补上）。两种来源在状态里长得一模一样，分不出来的
///   东西一律当 HealthKit 数据处理。丢了也不痛——重装后授权一次
///   HealthKit 就会自己回来。
/// - `healthHistory` / `healthDetails` / `metrics` / `recovery` /
///   `workouts` / `sleepNaps`：HealthKit 与 Google Health 派生。
/// - `reminderInbox` / `agent*`：正文里带着当时的 HRV 和心率偏离幅度，
///   属于健康数据，且只对本机有意义。
public struct PortableProfile: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int

    /// 生理性别。功能年龄和 PhenoAge 的常模都按它分组，缺了整条曲线就没法算。
    public var biologicalSex: BiologicalSex
    /// 体重、身高、体脂、腰围。体脂来自体脂秤或健身房 InBody 打印单，
    /// 腰围没有任何可穿戴测得到——全靠手输，丢了只能重新量。
    public var bodyMeasurements: [BodyMeasurement]
    /// 化验单九项。
    public var phenoAgeInputs: PhenoAgeInputs
    public var phenoAgeSourceReportID: UUID?
    public var phenoAgeAlgorithmVersionSeen: Int?
    /// 七项自测体能的当前值。
    public var functionalAgeInputs: FunctionalAgeInputs
    /// 历次完整体测。功能年龄的意义全在纵向对比上，这个数组才是重点。
    public var functionalAgeHistory: [FunctionalAgeMeasurement]
    public var functionalAgeGoals: [FunctionalTest: FunctionalTestGoal]
    /// 主观心情打卡。
    public var moodCheckIns: [MoodCheckIn]
    /// 用户逐行确认过的化验报告。必须跟 `phenoAgeSourceReportID` 一起走，
    /// 否则恢复出来的 PhenoAge 会指向一份不存在的报告。
    public var labReports: [LabReport]

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        biologicalSex: BiologicalSex = .unspecified,
        bodyMeasurements: [BodyMeasurement] = [],
        phenoAgeInputs: PhenoAgeInputs = PhenoAgeInputs(),
        phenoAgeSourceReportID: UUID? = nil,
        phenoAgeAlgorithmVersionSeen: Int? = nil,
        functionalAgeInputs: FunctionalAgeInputs = FunctionalAgeInputs(),
        functionalAgeHistory: [FunctionalAgeMeasurement] = [],
        functionalAgeGoals: [FunctionalTest: FunctionalTestGoal] = [:],
        moodCheckIns: [MoodCheckIn] = [],
        labReports: [LabReport] = []
    ) {
        self.schemaVersion = schemaVersion
        self.biologicalSex = biologicalSex
        self.bodyMeasurements = bodyMeasurements
        self.phenoAgeInputs = phenoAgeInputs
        self.phenoAgeSourceReportID = phenoAgeSourceReportID
        self.phenoAgeAlgorithmVersionSeen = phenoAgeAlgorithmVersionSeen
        self.functionalAgeInputs = functionalAgeInputs
        self.functionalAgeHistory = functionalAgeHistory
        self.functionalAgeGoals = functionalAgeGoals
        self.moodCheckIns = moodCheckIns
        self.labReports = labReports
    }

    /// 旧档没有 `schemaVersion`。当 v1 读——那是加这个字段之前唯一存在过的格式。
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(
            Int.self,
            forKey: .schemaVersion
        ) ?? 1
        biologicalSex = try container.decodeIfPresent(
            BiologicalSex.self,
            forKey: .biologicalSex
        ) ?? .unspecified
        bodyMeasurements = try container.decodeIfPresent(
            [BodyMeasurement].self,
            forKey: .bodyMeasurements
        ) ?? []
        phenoAgeInputs = try container.decodeIfPresent(
            PhenoAgeInputs.self,
            forKey: .phenoAgeInputs
        ) ?? PhenoAgeInputs()
        phenoAgeSourceReportID = try container.decodeIfPresent(
            UUID.self,
            forKey: .phenoAgeSourceReportID
        )
        phenoAgeAlgorithmVersionSeen = try container.decodeIfPresent(
            Int.self,
            forKey: .phenoAgeAlgorithmVersionSeen
        )
        functionalAgeInputs = try container.decodeIfPresent(
            FunctionalAgeInputs.self,
            forKey: .functionalAgeInputs
        ) ?? FunctionalAgeInputs()
        functionalAgeHistory = try container.decodeIfPresent(
            [FunctionalAgeMeasurement].self,
            forKey: .functionalAgeHistory
        ) ?? []
        functionalAgeGoals = try container.decodeIfPresent(
            [FunctionalTest: FunctionalTestGoal].self,
            forKey: .functionalAgeGoals
        ) ?? [:]
        moodCheckIns = try container.decodeIfPresent(
            [MoodCheckIn].self,
            forKey: .moodCheckIns
        ) ?? []
        labReports = try container.decodeIfPresent(
            [LabReport].self,
            forKey: .labReports
        ) ?? []
    }

    /// 从完整状态里摘出可搬运的部分。
    public init(from state: AsterState) {
        self.init(
            biologicalSex: state.biologicalSex,
            bodyMeasurements: state.bodyMeasurements,
            phenoAgeInputs: state.phenoAgeInputs,
            phenoAgeSourceReportID: state.phenoAgeSourceReportID,
            phenoAgeAlgorithmVersionSeen: state.phenoAgeAlgorithmVersionSeen,
            functionalAgeInputs: state.functionalAgeInputs,
            functionalAgeHistory: state.functionalAgeHistory,
            functionalAgeGoals: state.functionalAgeGoals,
            moodCheckIns: state.moodCheckIns,
            labReports: state.labReports
        )
    }

    /// 一条手输记录都没有。空档不值得上传，也不值得提示用户"导入成功"。
    public var isEmpty: Bool {
        biologicalSex == .unspecified &&
            bodyMeasurements.isEmpty &&
            phenoAgeInputs.values.isEmpty &&
            functionalAgeInputs.values.isEmpty &&
            functionalAgeHistory.isEmpty &&
            functionalAgeGoals.isEmpty &&
            moodCheckIns.isEmpty &&
            labReports.isEmpty
    }
}

/// 一次合并实际改了什么。界面要说得出"补回了 3 次体测"，
/// 而不是一句没有信息量的"导入成功"。
public struct PortableProfileMergeReport: Equatable, Sendable {
    public var bodyMeasurements = 0
    public var functionalAgeMeasurements = 0
    public var moodCheckIns = 0
    public var labReports = 0
    public var functionalAgeGoals = 0
    public var didFillBiologicalSex = false
    public var didFillPhenoAgeInputs = false
    public var didFillFunctionalAgeInputs = false

    public init() {}

    public var isEmpty: Bool {
        self == PortableProfileMergeReport()
    }

    public var changedRecordCount: Int {
        bodyMeasurements +
            functionalAgeMeasurements +
            moodCheckIns +
            labReports +
            functionalAgeGoals
    }
}

public extension AsterState {
    /// 把一份搬运档并进当前状态。
    ///
    /// 原则是**只补空缺，绝不覆盖本机已有的值**。导入的语义是"把丢掉的拿回来"，
    /// 不是"用旧档替换现在"——用户手上这台设备的数据永远更可信，
    /// 一次误导入不该毁掉今天刚填的东西。所以：
    ///
    /// - 数组按各自的天然主键去重后追加（体测按日期，其余按 id）
    /// - 标量与字典型输入只在本机为空时整体取用
    ///
    /// 代价是没法用导入来"回滚"。真要回滚，先清数据再导入。
    @discardableResult
    mutating func merge(_ profile: PortableProfile) -> PortableProfileMergeReport {
        var report = PortableProfileMergeReport()

        if biologicalSex == .unspecified, profile.biologicalSex != .unspecified {
            biologicalSex = profile.biologicalSex
            report.didFillBiologicalSex = true
        }

        // 用公开入口而不是直接写数组：体重、体脂、腰围的合法区间校验在那里，
        // 一份手改过的 JSON 不该绕开它。校验不过的那条跳过，不影响其余。
        let knownMeasurementTimestamps = Set(bodyMeasurements.map(\.timestamp))
        for measurement in profile.bodyMeasurements
            where !knownMeasurementTimestamps.contains(measurement.timestamp)
        {
            let added = try? addBodyMeasurement(
                weightKilograms: measurement.weightKilograms,
                heightCentimeters: measurement.heightCentimeters,
                bodyFatPercentage: measurement.bodyFatPercentage,
                waistCentimeters: measurement.waistCentimeters,
                at: measurement.timestamp
            )
            if added != nil {
                report.bodyMeasurements += 1
            }
        }

        // 报告要在 PhenoAge 之前并进来：`phenoAgeSourceReportID` 指向的报告
        // 必须已经在库里，否则界面上会出现一个点不开出处的生物年龄。
        let knownReportIDs = Set(labReports.map(\.id))
        for report_ in profile.labReports where !knownReportIDs.contains(report_.id) {
            if (try? saveLabReport(report_)) != nil {
                report.labReports += 1
            }
        }

        if phenoAgeInputs.values.isEmpty, !profile.phenoAgeInputs.values.isEmpty {
            phenoAgeInputs = profile.phenoAgeInputs
            // 出处只在它指向的报告真的并进来了时才跟着走。
            if let sourceID = profile.phenoAgeSourceReportID,
               labReports.contains(where: { $0.id == sourceID })
            {
                phenoAgeSourceReportID = sourceID
            }
            phenoAgeAlgorithmVersionSeen = profile.phenoAgeAlgorithmVersionSeen
            report.didFillPhenoAgeInputs = true
        }

        if functionalAgeInputs.values.isEmpty,
           !profile.functionalAgeInputs.values.isEmpty
        {
            functionalAgeInputs = profile.functionalAgeInputs
            report.didFillFunctionalAgeInputs = true
        }

        let knownMeasurementDates = Set(functionalAgeHistory.map(\.date))
        let incomingHistory = profile.functionalAgeHistory
            .filter { !knownMeasurementDates.contains($0.date) }
        if !incomingHistory.isEmpty {
            functionalAgeHistory.append(contentsOf: incomingHistory)
            functionalAgeHistory.sort { $0.date < $1.date }
            report.functionalAgeMeasurements = incomingHistory.count
        }

        for (test, goal) in profile.functionalAgeGoals
            where functionalAgeGoals[test] == nil
        {
            functionalAgeGoals[test] = goal
            report.functionalAgeGoals += 1
        }

        let knownCheckInIDs = Set(moodCheckIns.map(\.id))
        for checkIn in profile.moodCheckIns
            where !knownCheckInIDs.contains(checkIn.id)
        {
            addMoodCheckIn(checkIn)
            report.moodCheckIns += 1
        }

        return report
    }
}
