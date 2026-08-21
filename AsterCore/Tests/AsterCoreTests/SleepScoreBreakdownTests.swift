import Foundation
import Testing
@testable import AsterCore

@Suite("Sleep score breakdown")
struct SleepScoreBreakdownTests {
    private func snapshot(
        coreMinutes: Int,
        deepMinutes: Int,
        remMinutes: Int,
        awakeMinutes: Int
    ) -> SleepDetailSnapshot {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var cursor = start
        var segments: [SleepStageSegment] = []
        for (stage, minutes) in [
            (SleepStageKind.core, coreMinutes),
            (.deep, deepMinutes),
            (.rem, remMinutes),
            (.awake, awakeMinutes),
        ] where minutes > 0 {
            let end = cursor.addingTimeInterval(Double(minutes) * 60)
            segments.append(
                SleepStageSegment(stage: stage, start: cursor, end: end)
            )
            cursor = end
        }
        return .make(segments: segments, source: "测试", isLive: false)
    }

    @Test("记分卡各行之和等于圆环显示的总分")
    func breakdownSumsToQualityScore() {
        let candidates = [
            snapshot(coreMinutes: 198, deepMinutes: 124, remMinutes: 155, awakeMinutes: 19),
            snapshot(coreMinutes: 300, deepMinutes: 20, remMinutes: 30, awakeMinutes: 90),
            snapshot(coreMinutes: 120, deepMinutes: 0, remMinutes: 0, awakeMinutes: 0),
            snapshot(coreMinutes: 420, deepMinutes: 120, remMinutes: 120, awakeMinutes: 5),
        ]
        for sleep in candidates {
            let sum = sleep.scoreBreakdown.map(\.earnedScore).reduce(0, +)
            #expect(max(0, min(100, sum)) == sleep.qualityScore)
        }
    }

    @Test("有阶段数据时给出 时长/修复/中断 三行")
    func stageBreakdownStructure() {
        let sleep = snapshot(
            coreMinutes: 198,
            deepMinutes: 124,
            remMinutes: 155,
            awakeMinutes: 19
        )
        let rows = sleep.scoreBreakdown
        #expect(rows.map(\.id) == ["duration", "restoration", "awake"])
        #expect(rows[0].maximumScore == 75)
        #expect(rows[1].maximumScore == 25)
        #expect(rows[2].isPenalty)
        #expect(rows[2].earnedScore <= 0)
        // 观测值必须携带真实数字，评分才回答得了“为什么”。
        #expect(rows[0].observedValue.contains("时"))
        #expect(rows[1].observedValue.contains("%"))
        #expect(rows[2].observedValue.contains("19"))
    }

    @Test("只有总时长时降级为单行完成度，不虚构阶段分")
    func durationOnlyBreakdown() {
        let sleep = SleepDetailSnapshot.summary(
            asleepMinutes: 330,
            source: "测试",
            isLive: false
        )
        let rows = sleep.scoreBreakdown
        #expect(rows.count == 1)
        #expect(rows[0].maximumScore == 100)
        #expect(rows[0].earnedScore == sleep.qualityScore)
    }

    @Test("没有任何睡眠数据时不产生记分卡")
    func emptyBreakdown() {
        let sleep = HealthDetailsSnapshot.unavailable.sleep
        #expect(sleep.scoreBreakdown.isEmpty)
    }
}
