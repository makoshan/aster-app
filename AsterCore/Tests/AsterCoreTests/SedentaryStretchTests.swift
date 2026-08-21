import Testing
@testable import AsterCore

@Suite("Sedentary stretch")
struct SedentaryStretchTests {
    @Test("the 45-second guide settles before four slow arm cycles")
    func phases() {
        #expect(SedentaryStretchPlan.duration == 45)
        #expect(SedentaryStretchPlan.phase(atElapsed: -1) == .prepare)
        #expect(SedentaryStretchPlan.phase(atElapsed: 4.99) == .prepare)
        #expect(SedentaryStretchPlan.phase(atElapsed: 5) == .inhale)
        #expect(SedentaryStretchPlan.phase(atElapsed: 9.99) == .inhale)
        #expect(SedentaryStretchPlan.phase(atElapsed: 10) == .exhale)
        #expect(SedentaryStretchPlan.phase(atElapsed: 14.99) == .exhale)
        #expect(SedentaryStretchPlan.phase(atElapsed: 15) == .inhale)
        #expect(SedentaryStretchPlan.phase(atElapsed: 45) == .complete)
    }

    @Test("arm progress rises on inhale and returns on exhale")
    func armProgress() {
        #expect(SedentaryStretchPlan.armLift(atElapsed: 4) == 0)
        #expect(SedentaryStretchPlan.armLift(atElapsed: 5) == 0)
        #expect(SedentaryStretchPlan.armLift(atElapsed: 7.5) == 0.5)
        #expect(SedentaryStretchPlan.armLift(atElapsed: 10) == 1)
        #expect(SedentaryStretchPlan.armLift(atElapsed: 12.5) == 0.5)
        #expect(SedentaryStretchPlan.armLift(atElapsed: 15) == 0)
        #expect(SedentaryStretchPlan.armLift(atElapsed: 45) == 0)
    }
}
