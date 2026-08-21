import Foundation
import Testing
@testable import AsterCore

@Suite("Portable profile: the only state allowed to leave the device")
struct PortableProfileTests {
    private func emptyState() -> AsterState {
        AsterState(
            recovery: RecoverySnapshot(
                score: 0,
                status: "数据不足",
                deltaFromYesterday: 0
            ),
            metrics: [],
            currentMeal: MealDraft(title: "待记录餐食", items: []),
            timeline: []
        )
    }

    private func confirmedResult() -> LabResult {
        LabResult(
            rawName: "白蛋白",
            value: "45",
            numericValue: 45,
            wasConfirmedByUser: true
        )
    }

    private func report(id: UUID = UUID()) -> LabReport {
        LabReport(
            id: id,
            collectedAt: Date(timeIntervalSince1970: 1_786_000_000),
            issuedAt: nil,
            facility: "示例体检机构",
            source: .manual,
            sourceDocumentSHA256: nil,
            results: [confirmedResult()],
            isAvailableForAISelection: false,
            createdAt: Date(timeIntervalSince1970: 1_786_000_100)
        )
    }

    // MARK: - 白名单

    @Test("出生日期不进搬运档：它可能是 HealthKit 读回来的，来源分不出来")
    func birthDateNeverTravels() throws {
        var state = emptyState()
        state.birthDate = Date(timeIntervalSince1970: 500_000_000)
        state.biologicalSex = .female

        let profile = PortableProfile(from: state)
        let json = try #require(
            String(data: try JSONEncoder().encode(profile), encoding: .utf8)
        )

        // 编码后的 JSON 里不能出现这个键——类型上没有，序列化后也不该有。
        #expect(!json.contains("birthDate"))
        #expect(profile.biologicalSex == .female)
    }

    @Test("空状态摘出来的搬运档是空的，不值得上传")
    func emptyStateProducesEmptyProfile() {
        #expect(PortableProfile(from: emptyState()).isEmpty)
    }

    @Test("编解码往返保真")
    func codableRoundTrip() throws {
        var state = emptyState()
        state.biologicalSex = .male
        state.functionalAgeInputs[.pushups] = 30
        state.functionalAgeGoals[.pushups] = FunctionalTestGoal(minimum: 20)
        state.addMoodCheckIn(
            MoodCheckIn(
                recordedAt: Date(timeIntervalSince1970: 1_786_100_000),
                valence: .pleasant
            )
        )
        try state.addBodyMeasurement(
            weightKilograms: 70,
            heightCentimeters: 175,
            at: Date(timeIntervalSince1970: 1_786_000_000)
        )

        let profile = PortableProfile(from: state)
        let data = try JSONEncoder().encode(profile)
        let decoded = try JSONDecoder().decode(PortableProfile.self, from: data)

        #expect(decoded == profile)
    }

    @Test("旧档没有 schemaVersion，按 v1 读")
    func legacyProfileWithoutSchemaVersion() throws {
        let json = Data(#"{"biologicalSex":"male"}"#.utf8)
        let decoded = try JSONDecoder().decode(PortableProfile.self, from: json)

        #expect(decoded.schemaVersion == 1)
        #expect(decoded.biologicalSex == .male)
        #expect(decoded.bodyMeasurements.isEmpty)
    }

    @Test("搬运档能直接读整库导出文件：导入不需要第二套解码路径")
    func decodesFullStateExport() throws {
        // `prepareDataExport` 导的是完整 AsterState，字段名与搬运档一致，
        // 所以一次 decode 同时吃两种文件。谁改了 AsterState 的 CodingKeys，
        // 这条会先红——那正是"从文件恢复"会静默失效的地方。
        var state = emptyState()
        state.biologicalSex = .female
        state.functionalAgeInputs[.pushups] = 25
        state.phenoAgeInputs[.albumin] = 45
        try state.addBodyMeasurement(
            weightKilograms: 62,
            at: Date(timeIntervalSince1970: 1_786_000_000)
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let profile = try decoder.decode(
            PortableProfile.self,
            from: try encoder.encode(state)
        )

        #expect(profile.biologicalSex == .female)
        #expect(profile.functionalAgeInputs[.pushups] == 25)
        #expect(profile.phenoAgeInputs[.albumin] == 45)
        #expect(profile.bodyMeasurements.count == 1)
    }

    // MARK: - 合并：只补空缺

    @Test("重装后的空状态：手输数据整套补回来")
    func mergeRestoresIntoEmptyState() throws {
        var source = emptyState()
        source.biologicalSex = .female
        source.functionalAgeInputs[.pushups] = 25
        source.phenoAgeInputs[.albumin] = 45
        try source.addBodyMeasurement(
            weightKilograms: 62,
            heightCentimeters: 168,
            bodyFatPercentage: 24,
            waistCentimeters: 72,
            at: Date(timeIntervalSince1970: 1_786_000_000)
        )
        source.functionalAgeHistory = [
            FunctionalAgeMeasurement(
                date: Date(timeIntervalSince1970: 1_786_000_000),
                values: [.pushups: 25],
                estimatedAge: 33,
                chronologicalAge: 36
            ),
        ]
        source.addMoodCheckIn(
            MoodCheckIn(
                recordedAt: Date(timeIntervalSince1970: 1_786_100_000),
                valence: .pleasant
            )
        )

        var restored = emptyState()
        let report = restored.merge(PortableProfile(from: source))

        #expect(restored.biologicalSex == .female)
        #expect(restored.functionalAgeInputs[.pushups] == 25)
        #expect(restored.phenoAgeInputs[.albumin] == 45)
        #expect(restored.bodyMeasurements.count == 1)
        #expect(restored.bodyMeasurements.first?.waistCentimeters == 72)
        #expect(restored.functionalAgeHistory.count == 1)
        #expect(restored.moodCheckIns.count == 1)
        #expect(report.bodyMeasurements == 1)
        #expect(report.functionalAgeMeasurements == 1)
        #expect(report.moodCheckIns == 1)
        #expect(report.didFillBiologicalSex)
        #expect(!report.isEmpty)
    }

    @Test("本机已有值时导入不覆盖：今天填的不能被旧档冲掉")
    func mergeNeverOverwritesLocalValues() throws {
        var incoming = emptyState()
        incoming.biologicalSex = .male
        incoming.functionalAgeInputs[.pushups] = 10
        incoming.phenoAgeInputs[.albumin] = 30

        var local = emptyState()
        local.biologicalSex = .female
        local.functionalAgeInputs[.pushups] = 40
        local.phenoAgeInputs[.albumin] = 48

        let report = local.merge(PortableProfile(from: incoming))

        #expect(local.biologicalSex == .female)
        #expect(local.functionalAgeInputs[.pushups] == 40)
        #expect(local.phenoAgeInputs[.albumin] == 48)
        #expect(!report.didFillBiologicalSex)
        #expect(!report.didFillFunctionalAgeInputs)
        #expect(!report.didFillPhenoAgeInputs)
    }

    @Test("重复导入同一份档案不产生重复记录")
    func mergeIsIdempotent() throws {
        var source = emptyState()
        try source.addBodyMeasurement(
            weightKilograms: 70,
            at: Date(timeIntervalSince1970: 1_786_000_000)
        )
        source.addMoodCheckIn(
            MoodCheckIn(
                recordedAt: Date(timeIntervalSince1970: 1_786_100_000),
                valence: .neutral
            )
        )
        source.functionalAgeHistory = [
            FunctionalAgeMeasurement(
                date: Date(timeIntervalSince1970: 1_786_000_000),
                values: [.pushups: 25],
                estimatedAge: 33,
                chronologicalAge: 36
            ),
        ]
        let profile = PortableProfile(from: source)

        var target = emptyState()
        target.merge(profile)
        let second = target.merge(profile)

        #expect(target.bodyMeasurements.count == 1)
        #expect(target.moodCheckIns.count == 1)
        #expect(target.functionalAgeHistory.count == 1)
        #expect(second.isEmpty)
    }

    @Test("体测历史按日期归并并保持升序")
    func functionalAgeHistoryMergesSorted() {
        func measurement(_ seconds: TimeInterval) -> FunctionalAgeMeasurement {
            FunctionalAgeMeasurement(
                date: Date(timeIntervalSince1970: seconds),
                values: [.pushups: 20],
                estimatedAge: 40,
                chronologicalAge: 38
            )
        }

        var local = emptyState()
        local.functionalAgeHistory = [measurement(200)]

        var incoming = emptyState()
        incoming.functionalAgeHistory = [measurement(100), measurement(300)]

        let report = local.merge(PortableProfile(from: incoming))

        #expect(
            local.functionalAgeHistory.map(\.date) == [
                Date(timeIntervalSince1970: 100),
                Date(timeIntervalSince1970: 200),
                Date(timeIntervalSince1970: 300),
            ]
        )
        #expect(report.functionalAgeMeasurements == 2)
    }

    // MARK: - 化验报告与 PhenoAge 的先后

    @Test("化验报告先并进来，PhenoAge 的出处才不会指向不存在的报告")
    func labReportsMergeBeforePhenoAgeSource() throws {
        let reportID = UUID()
        var source = emptyState()
        try source.saveLabReport(report(id: reportID))
        source.phenoAgeInputs[.albumin] = 45
        source.phenoAgeSourceReportID = reportID

        var target = emptyState()
        let merged = target.merge(PortableProfile(from: source))

        #expect(target.labReports.map(\.id) == [reportID])
        #expect(target.phenoAgeSourceReportID == reportID)
        #expect(merged.labReports == 1)
        #expect(merged.didFillPhenoAgeInputs)
    }

    @Test("出处报告缺失时，PhenoAge 的值照收，但不留悬空的出处")
    func phenoAgeSourceDroppedWhenReportMissing() {
        var profile = PortableProfile()
        profile.phenoAgeInputs[.albumin] = 45
        profile.phenoAgeSourceReportID = UUID()

        var target = emptyState()
        target.merge(profile)

        #expect(target.phenoAgeInputs[.albumin] == 45)
        #expect(target.phenoAgeSourceReportID == nil)
    }

    // MARK: - 脏数据

    @Test("手改过的 JSON 里的越界体重被挡下，同一批里的合法记录照样并进来")
    func invalidMeasurementFromJSONIsSkipped() throws {
        // `BodyMeasurement.init` 会把体重 clamp 进 20…400，所以构造不出越界值。
        // 真正的脏数据只能从 JSON 来——Codable 合成的解码器绕过 init，
        // 这也正是 merge 必须走 `addBodyMeasurement` 校验入口的原因。
        var clean = PortableProfile()
        clean.bodyMeasurements = [
            BodyMeasurement(
                timestamp: Date(timeIntervalSince1970: 1_786_000_000),
                weightKilograms: 70,
                heightCentimeters: 175
            ),
            BodyMeasurement(
                timestamp: Date(timeIntervalSince1970: 1_786_100_000),
                weightKilograms: 65
            ),
        ]
        let tampered = try #require(
            String(data: try JSONEncoder().encode(clean), encoding: .utf8)
        ).replacingOccurrences(of: "\"weightKilograms\":65", with: "\"weightKilograms\":4")
        let profile = try JSONDecoder().decode(
            PortableProfile.self,
            from: Data(tampered.utf8)
        )
        #expect(profile.bodyMeasurements.contains { $0.weightKilograms == 4 })

        var target = emptyState()
        let report = target.merge(profile)

        #expect(target.bodyMeasurements.count == 1)
        #expect(target.bodyMeasurements.first?.weightKilograms == 70)
        #expect(report.bodyMeasurements == 1)
    }
}
