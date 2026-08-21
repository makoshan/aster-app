import Foundation
import Testing
@testable import AsterCore

@Suite("PhenoAge")
struct PhenoAgeTests {
    @Test("requires all nine biomarkers")
    func requiresAllBiomarkers() {
        var inputs = PhenoAgeInputs()
        inputs[.albumin] = 42

        #expect(inputs.missingBiomarkers.count == 8)
        #expect(PhenoAgeCalculator.calculate(chronologicalAge: 45.0, inputs: inputs) == nil)
    }

    /// 生日当天 PhenoAge 不该跳。整年输入会让 8/22 和 8/23 差出约 0.9 岁，
    /// 身体没变，只是过了个生日——这是换成小数年龄要挡住的那件事。
    @Test("phenotypic age does not jump across a birthday")
    func birthdayDoesNotJump() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        var state = AsterState.production
        state.birthDate = try #require(
            calendar.date(from: DateComponents(year: 1992, month: 8, day: 23))
        )
        state.phenoAgeInputs = PhenoAgeInputs(values: [
            .albumin: 45.8,
            .creatinine: 76.1,
            .glucose: 4.56,
            .cReactiveProtein: 1.32,
            .lymphocytePercentage: 40.4,
            .meanCellVolume: 93.9,
            .redCellDistributionWidth: 13.2,
            .alkalinePhosphatase: 64,
            .whiteBloodCellCount: 5.2,
        ])
        let dayBefore = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 8, day: 22))
        )
        let birthday = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 8, day: 23))
        )

        let before = try #require(state.phenoAge(on: dayBefore, calendar: calendar))
        let after = try #require(state.phenoAge(on: birthday, calendar: calendar))
        #expect(abs(after - before) < 0.01)

        // 精确年龄本身也要连续：生日前一天差一点点到 34，当天正好 34。
        let ageBefore = try #require(
            state.preciseChronologicalAge(on: dayBefore, calendar: calendar)
        )
        let ageAfter = try #require(
            state.preciseChronologicalAge(on: birthday, calendar: calendar)
        )
        #expect(ageBefore > 33.99 && ageBefore < 34.0)
        #expect(abs(ageAfter - 34.0) < 0.0001)
    }

    @Test("reproduces the published equation")
    func publishedEquation() throws {
        let inputs = PhenoAgeInputs(values: [
            .albumin: 42,
            .creatinine: 79.56,
            .glucose: 85.0 / 18.0,
            .cReactiveProtein: 0.5,
            .lymphocytePercentage: 30,
            .meanCellVolume: 89,
            .redCellDistributionWidth: 12.5,
            .alkalinePhosphatase: 65,
            .whiteBloodCellCount: 6.2,
        ])

        let result = try #require(
            PhenoAgeCalculator.calculate(chronologicalAge: 45.0, inputs: inputs)
        )
        #expect(abs(result - 37.4914678987) < 0.000_001)
    }

    @Test("biomarkers persist with the encrypted app state")
    func persistsWithState() throws {
        var state = AsterState.production
        state.updatePhenoAgeBiomarker(.albumin, value: 42)

        let restored = try JSONDecoder().decode(
            AsterState.self,
            from: JSONEncoder().encode(state)
        )
        #expect(restored.phenoAgeInputs[.albumin] == 42)
        #expect(restored.phenoAgeInputs.missingBiomarkers.count == 8)
    }

    @Test("algorithm version changes are surfaced, but only to people who saw the old one")
    func algorithmVersionChanges() {
        var complete = AsterState.production
        complete.birthDate = Calendar(identifier: .gregorian)
            .date(from: DateComponents(year: 1992, month: 8, day: 23))
        for biomarker in PhenoAgeBiomarker.allCases {
            complete.phenoAgeInputs[biomarker] = sampleValue(for: biomarker)
        }
        #expect(complete.phenoAge() != nil)

        // 旧档：填过指标、没记过版本 —— 他们确实看过 v1 的数，要提示
        #expect(complete.phenoAgeAlgorithmVersionSeen == nil)
        #expect(complete.phenoAgeAlgorithmChanges == [2])

        // 看过之后不再提示
        complete.acknowledgePhenoAgeAlgorithm()
        #expect(complete.phenoAgeAlgorithmVersionSeen == PhenoAgeAlgorithm.version)
        #expect(complete.phenoAgeAlgorithmChanges.isEmpty)

        // 算不出结果时没有"和上次比"这回事
        var noBirthDate = complete
        noBirthDate.birthDate = nil
        noBirthDate.phenoAgeAlgorithmVersionSeen = 1
        #expect(noBirthDate.phenoAge() == nil)
        #expect(noBirthDate.phenoAgeAlgorithmChanges.isEmpty)

        // 标签进 provenance 用，改版本必须跟着变
        #expect(PhenoAgeAlgorithm.label == "levine-2018-phenoage-v2")
        #expect(PhenoAgeAlgorithm.changes(since: PhenoAgeAlgorithm.version).isEmpty)
        #expect(PhenoAgeAlgorithm.changes(since: 0) == [1, 2])
    }

    private func sampleValue(for biomarker: PhenoAgeBiomarker) -> Double {
        switch biomarker {
        case .albumin: 45.8
        case .creatinine: 76.1
        case .glucose: 4.56
        case .cReactiveProtein: 1.32
        case .lymphocytePercentage: 40.4
        case .meanCellVolume: 93.9
        case .redCellDistributionWidth: 13.2
        case .alkalinePhosphatase: 64
        case .whiteBloodCellCount: 5.2
        }
    }
}
