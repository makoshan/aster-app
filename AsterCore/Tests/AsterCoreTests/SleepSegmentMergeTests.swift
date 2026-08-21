import Foundation
import Testing
@testable import AsterCore

@Suite("Sleep segment merge")
struct SleepSegmentMergeTests {
    private static let night = Date(timeIntervalSince1970: 1_786_060_800)  // 23:00 基准

    private static func seg(
        _ stage: SleepStageKind, _ fromMinutes: Int, _ toMinutes: Int
    ) -> SleepStageSegment {
        SleepStageSegment(
            stage: stage,
            start: night.addingTimeInterval(TimeInterval(fromMinutes * 60)),
            end: night.addingTimeInterval(TimeInterval(toMinutes * 60))
        )
    }

    private static func totalAsleep(_ segments: [SleepStageSegment]) -> Int {
        let m = SleepSegmentMerge.stageMinutes(segments)
        return [.core, .deep, .rem].reduce(0) { $0 + (m[$1] ?? 0) }
    }

    /// 线上那个 bug：7 小时被算成 27 小时 35 分。
    @Test("同一夜被多个来源各写一份，总时长不翻倍")
    func overlappingSourcesDoNotMultiply() {
        let oneSource = [Self.seg(.core, 0, 420)]
        // Fitbit 写整段 + 分期，另一个 App 又写一份整段：四份重叠。
        let manySources = [
            Self.seg(.core, 0, 420),
            Self.seg(.core, 0, 420),
            Self.seg(.core, 0, 420),
            Self.seg(.core, 0, 420),
        ]
        #expect(Self.totalAsleep(oneSource) == 420)
        #expect(Self.totalAsleep(manySources) == 420)
    }

    @Test("整段「睡着」与分期重叠时，分期赢——不丢掉更细的信息")
    func specificStagesWinOverCoarseOnes() {
        let segments = [
            Self.seg(.core, 0, 420),      // 一整段
            Self.seg(.deep, 30, 90),      // 其中一段深睡
            Self.seg(.rem, 120, 180),     // 其中一段 REM
        ]
        let minutes = SleepSegmentMerge.stageMinutes(segments)
        #expect(minutes[.deep] == 60)
        #expect(minutes[.rem] == 60)
        // core 只剩没被深睡/REM 占掉的部分
        #expect(minutes[.core] == 420 - 60 - 60)
        // 总时长仍是这一夜的真实长度
        #expect(Self.totalAsleep(segments) == 420)
    }

    @Test("不重叠的分段原样保留")
    func disjointSegmentsAreUntouched() {
        let segments = [Self.seg(.core, 0, 60), Self.seg(.deep, 60, 90), Self.seg(.rem, 90, 120)]
        #expect(SleepSegmentMerge.deduplicated(segments).count == 3)
        #expect(Self.totalAsleep(segments) == 120)
    }

    @Test("清醒段不计入睡着时长，但也参与去重")
    func awakeIsExcludedFromAsleepTotal() {
        let segments = [Self.seg(.core, 0, 420), Self.seg(.awake, 100, 130)]
        let minutes = SleepSegmentMerge.stageMinutes(segments)
        // awake 具体度最低，被 core 覆盖后不占时间
        #expect(minutes[.awake] == 0)
        #expect(Self.totalAsleep(segments) == 420)
    }

    @Test("部分重叠：只算并集，不算两段之和")
    func partialOverlapCountsUnionOnly() {
        let segments = [Self.seg(.core, 0, 240), Self.seg(.core, 180, 420)]
        #expect(Self.totalAsleep(segments) == 420)
    }

    @Test("去重结果两两不重叠")
    func resultHasNoOverlap() {
        let segments = [
            Self.seg(.core, 0, 420), Self.seg(.deep, 30, 90),
            Self.seg(.rem, 60, 180), Self.seg(.awake, 200, 260),
            Self.seg(.core, 100, 500),
        ]
        let merged = SleepSegmentMerge.deduplicated(segments)
        for (a, b) in zip(merged, merged.dropFirst()) {
            #expect(a.end <= b.start, "去重后仍有重叠：\(a.end) > \(b.start)")
        }
    }

    @Test("区间并集：给没有分期的那条路用")
    func unionMinutesMergesOverlaps() {
        let n = Self.night
        func iv(_ a: Int, _ b: Int) -> (start: Date, end: Date) {
            (n.addingTimeInterval(TimeInterval(a * 60)), n.addingTimeInterval(TimeInterval(b * 60)))
        }
        #expect(SleepSegmentMerge.unionMinutes([iv(0, 420), iv(0, 420)]) == 420)
        #expect(SleepSegmentMerge.unionMinutes([iv(0, 240), iv(180, 420)]) == 420)
        #expect(SleepSegmentMerge.unionMinutes([iv(0, 60), iv(120, 180)]) == 120)
        #expect(SleepSegmentMerge.unionMinutes([]) == 0)
    }
}
