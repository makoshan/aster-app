import Foundation
import Testing

@testable import AsterCore

@Suite("Robust baseline")
struct RobustBaselineTests {
    @Test("the centre is the median, so one outlier cannot drag the baseline")
    func medianResistsOutliers() {
        let steady = RobustBaseline(values: [60, 62, 58, 61, 59])
        let withOutlier = RobustBaseline(values: [60, 62, 58, 61, 59, 5])

        #expect(steady?.center == 60)
        // 平均值会被 5 拉到 50.8；中位数只从 60 移到 59.5。
        #expect(withOutlier?.center == 59.5)
    }

    @Test("the median of an even sample count averages the two middle values")
    func medianOfEvenCount() {
        #expect(RobustBaseline.median([1, 2, 3, 4]) == 2.5)
        #expect(RobustBaseline.median([3, 1, 4, 2]) == 2.5)
        #expect(RobustBaseline.median([]) == nil)
    }

    @Test("an empty history has no baseline at all")
    func emptyValuesProduceNoBaseline() {
        #expect(RobustBaseline(values: [Double]()) == nil)
    }

    @Test("the same deviation is significant for a steady person and noise for a volatile one")
    func scaleAdaptsToPersonalVariation() {
        let steady = RobustBaseline(values: [60, 61, 60, 59, 60, 61])
        let volatile = RobustBaseline(values: [40, 80, 45, 75, 44, 78])

        // 两个人的中心都是 60，今天都是 50（−16.7%）。
        #expect(steady?.center == 60)
        #expect(volatile?.center == 60)
        #expect(steady?.exceedsOwnVariation(50, minimumZ: 2) == true)
        #expect(volatile?.exceedsOwnVariation(50, minimumZ: 2) == false)
    }

    @Test("a constant history has no variation to compare against and never blocks a verdict")
    func constantHistoryFallsBackToThresholdsOnly() {
        let constant = RobustBaseline(values: [60, 60, 60, 60])

        #expect(constant?.scale == 0)
        #expect(constant?.robustZ(50) == nil)
        #expect(constant?.exceedsOwnVariation(50, minimumZ: 2) == true)
    }

    @Test("a zero or negative centre yields no relative delta instead of dividing by zero")
    func guardsAgainstZeroCentre() {
        let zeroed = RobustBaseline(values: [0, 0, 0])

        #expect(zeroed?.relativeDelta(10) == nil)
    }
}
