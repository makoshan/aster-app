import Foundation

/// 把重叠的睡眠分段压成互不重叠的时间轴。
///
/// Apple 健康里同一夜经常被多个来源各写一份：Fitbit 写一整段
/// `asleepUnspecified`，同时又写 core/deep/REM 分期；再叠上手机或别的 App。
/// 这些区间在时间上重叠，**直接把时长相加就是把一夜算成好几夜**——
/// 线上出现过 7 小时被算成 27 小时 35 分。
///
/// 一段时间只能属于一个阶段。重叠时的裁决规则：
/// **更具体的阶段赢**（deep/REM > core > awake），同级则先开始的赢。
/// 理由：写「深睡 23:30–00:00」的来源比写「睡着 23:00–06:00」的来源
/// 掌握更多信息；反过来用粗粒度覆盖细粒度，等于把已知的东西丢掉。
public enum SleepSegmentMerge {
    /// 数字越大越具体，重叠时优先保留。
    static func specificity(_ stage: SleepStageKind) -> Int {
        switch stage {
        case .deep, .rem: 3
        case .core: 2
        case .awake: 1
        }
    }

    /// - Returns: 按开始时间排序、两两不重叠的分段。总时长因此等于并集长度。
    public static func deduplicated(_ segments: [SleepStageSegment]) -> [SleepStageSegment] {
        // 具体的先放，同级早的先放——后面的只能填空隙。
        let ordered = segments
            .filter { $0.end > $0.start }
            .sorted {
                let lhs = specificity($0.stage), rhs = specificity($1.stage)
                return lhs == rhs ? $0.start < $1.start : lhs > rhs
            }

        var claimed: [(start: Date, end: Date)] = []
        var result: [SleepStageSegment] = []

        for segment in ordered {
            // 减去已经被更具体的阶段占掉的部分，剩下的空隙才归这一段。
            var gaps = [(start: segment.start, end: segment.end)]
            for taken in claimed {
                var next: [(start: Date, end: Date)] = []
                for gap in gaps {
                    if taken.end <= gap.start || taken.start >= gap.end {
                        next.append(gap)
                        continue
                    }
                    if taken.start > gap.start { next.append((gap.start, taken.start)) }
                    if taken.end < gap.end { next.append((taken.end, gap.end)) }
                }
                gaps = next
            }
            for gap in gaps where gap.end > gap.start {
                result.append(
                    SleepStageSegment(stage: segment.stage, start: gap.start, end: gap.end)
                )
                claimed.append(gap)
            }
        }
        return result.sorted { $0.start < $1.start }
    }

    /// 去重之后各阶段各多少分钟。
    public static func stageMinutes(
        _ segments: [SleepStageSegment]
    ) -> [SleepStageKind: Int] {
        var totals = Dictionary(
            uniqueKeysWithValues: SleepStageKind.allCases.map { ($0, 0) }
        )
        for segment in deduplicated(segments) {
            totals[segment.stage, default: 0] += segment.minutes
        }
        return totals
    }

    /// 一组时间区间的并集长度（分钟）。给「整段睡着」那条没有分期的路用。
    public static func unionMinutes(_ intervals: [(start: Date, end: Date)]) -> Int {
        let sorted = intervals.filter { $0.end > $0.start }.sorted { $0.start < $1.start }
        guard var current = sorted.first else { return 0 }
        var total: TimeInterval = 0
        for interval in sorted.dropFirst() {
            if interval.start > current.end {
                total += current.end.timeIntervalSince(current.start)
                current = interval
            } else if interval.end > current.end {
                current.end = interval.end
            }
        }
        total += current.end.timeIntervalSince(current.start)
        return max(0, Int(total / 60))
    }
}
