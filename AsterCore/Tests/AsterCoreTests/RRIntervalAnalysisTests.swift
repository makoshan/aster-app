import Foundation
import Testing

@testable import AsterCore

@Suite("R-R 间期质检与窗口")
struct RRIntervalWindowTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    /// 按给定的间期序列铺一条时间轴：每一拍的时刻是它自己结束的那一刻，
    /// 与 BLE 通知里"这批间期紧接着上一批"的语义一致。
    private func intervals(_ millis: [Double], from origin: Date? = nil) -> [RRIntervalAnalysis.RRInterval] {
        var at = origin ?? start
        return millis.map { ms in
            at = at.addingTimeInterval(ms / 1_000)
            return RRIntervalAnalysis.RRInterval(at: at, seconds: ms / 1_000)
        }
    }

    /// 填满一个 5 分钟窗口所需的等值间期数（800ms → 375 拍）。
    private func filler(_ ms: Double, seconds: Double = 300) -> [Double] {
        Array(repeating: ms, count: Int((seconds * 1_000 / ms).rounded(.up)))
    }

    @Test("生理范围外的间期被丢弃")
    func rejectsOutOfRangeIntervals() {
        let kept = RRIntervalAnalysis.validIntervals(
            intervals(filler(800) + [250, 1_600, 820])
        )
        // 250ms 和 1600ms 出界；820ms 与前一拍 800ms 相差 2.5%，保留。
        #expect(kept.count == filler(800).count + 1)
        #expect(kept.last?.milliseconds == 820)
    }

    @Test("突变超过 20% 丢弃，但等值连拍必须保留")
    func rejectsJumpsButKeepsIdenticalBeats() {
        // 等值连拍：HealthyPi 固件把它们当重复包丢掉，导致 RMSSD 偏高。
        // 我们有意保留——心率极稳时本来就该出现相同的间期。
        let identical = RRIntervalAnalysis.validIntervals(intervals([800, 800, 800, 800]))
        #expect(identical.count == 4)

        // 800 → 1000 是 25% 突变，丢弃；随后的 810 与最后一个保留值 800 比较。
        let withJump = RRIntervalAnalysis.validIntervals(intervals([800, 1_000, 810]))
        #expect(withJump.map(\.milliseconds) == [800, 810])
    }

    @Test("RMSSD 与手算一致，且用 N−1 样本口径")
    func rmssdMatchesHandCalculation() throws {
        // 相邻差：+20, −20, +20 → 平方和 1200，除以 (4−1) → 400 → 开方 20。
        let sample = try #require(
            RRIntervalAnalysis.windows(intervals: intervals(
                Array(repeating: [800.0, 820, 800, 820], count: 100).flatMap { $0 }
            )).first
        )
        #expect(abs(sample.rmssdMilliseconds - 20) < 0.001)
        // 平均间期 810ms → 60 / 0.81 ≈ 74.07 bpm
        #expect(abs(sample.meanHeartRate - 74.07) < 0.1)
    }

    @Test("有效间期不足 30 的窗口不产出")
    func tooFewIntervalsProducesNothing() {
        // 20 拍非常慢的心跳：时间够长但样本太少，统计量不可信。
        #expect(RRIntervalAnalysis.windows(intervals: intervals(Array(repeating: 1_400, count: 20))).isEmpty)
    }

    @Test("时间覆盖率不足 50% 的窗口不产出——不拿凑出来的数充数")
    func lowCoverageProducesNothing() {
        // 100 拍 × 800ms = 80 秒，只覆盖 5 分钟窗口的 27%。
        #expect(RRIntervalAnalysis.windows(intervals: intervals(Array(repeating: 800, count: 100))).isEmpty)
    }

    @Test("连续多窗按 5 分钟切分，各自独立判定")
    func splitsIntoFiveMinuteWindows() {
        let twoWindows = RRIntervalAnalysis.windows(
            intervals: intervals(filler(800, seconds: 620))
        )
        #expect(twoWindows.count == 2)
        #expect(
            abs(twoWindows[1].start.timeIntervalSince(twoWindows[0].start) - 300) < 1
        )
    }
}

@Suite("整夜 HRV 汇总")
struct RRIntervalNightSummaryTests {
    private let bedtime = Date(timeIntervalSince1970: 1_800_000_000)

    private func window(
        offsetMinutes: Double,
        rmssd: Double,
        heartRate: Double = 58
    ) -> RRIntervalAnalysis.WindowSample {
        RRIntervalAnalysis.WindowSample(
            start: bedtime.addingTimeInterval(offsetMinutes * 60),
            rmssdMilliseconds: rmssd,
            meanHeartRate: heartRate,
            intervalCount: 300
        )
    }

    @Test("整夜取窗口中位数，一段失眠不该拖垮全夜")
    func usesMedianAcrossWindows() throws {
        // 7 小时会话，覆盖足够；其中一个窗口 RMSSD 极低。
        let windows = (0..<84).map {
            window(offsetMinutes: Double($0) * 5, rmssd: $0 == 40 ? 8 : 45)
        }
        let summary = try #require(
            RRIntervalAnalysis.nightlySummary(
                windows: windows,
                sessionSpan: bedtime...bedtime.addingTimeInterval(7 * 3_600)
            )
        )
        #expect(summary.rmssdMilliseconds == 45)
        #expect(summary.method == .rmssd)
    }

    @Test("夜间最低心率取窗口均值的最小值")
    func nightlyLowComesFromWindows() throws {
        var windows = (0..<84).map {
            window(offsetMinutes: Double($0) * 5, rmssd: 45, heartRate: 60)
        }
        windows[30] = window(offsetMinutes: 150, rmssd: 45, heartRate: 49)
        let summary = try #require(
            RRIntervalAnalysis.nightlySummary(
                windows: windows,
                sessionSpan: bedtime...bedtime.addingTimeInterval(7 * 3_600)
            )
        )
        #expect(summary.nightlyLowHeartRate == 49)
    }

    @Test("会话覆盖率不足一半时什么都不写——缺失就是缺失")
    func insufficientCoverageWritesNothing() {
        // 7 小时会话里只有 1 小时有有效窗口（12 个 × 5 分钟）。
        let windows = (0..<12).map {
            window(offsetMinutes: Double($0) * 5, rmssd: 45)
        }
        #expect(
            RRIntervalAnalysis.nightlySummary(
                windows: windows,
                sessionSpan: bedtime...bedtime.addingTimeInterval(7 * 3_600)
            ) == nil
        )
    }

    @Test("没有任何窗口时不返回 0")
    func noWindowsIsNilNotZero() {
        #expect(
            RRIntervalAnalysis.nightlySummary(
                windows: [],
                sessionSpan: bedtime...bedtime.addingTimeInterval(7 * 3_600)
            ) == nil
        )
    }
}

@Suite("臂带记录落盘")
struct NightlyBandRecordTests {
    private let calendar = Calendar(identifier: .gregorian)

    private func day(_ d: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 8, day: d))!
    }

    private func summary(
        rmssd: Int,
        low: Int = 52,
        endedAt: Date? = nil
    ) -> RRIntervalAnalysis.NightSummary {
        RRIntervalAnalysis.NightSummary(
            rmssdMilliseconds: rmssd,
            nightlyLowHeartRate: low,
            windowCount: 80,
            coverage: 0.9,
            endedAt: endedAt ?? day(14)
        )
    }

    @Test("臂带记录标 RMSSD 口径与自己的来源，挂在醒来那天")
    func writesWithOwnMethodAndSource() throws {
        var state = AsterState.production
        state.apply(
            nightlyBand: summary(rmssd: 44),
            wakeDay: day(14),
            source: "BLE 臂带",
            calendar: calendar
        )
        let record = try #require(state.healthHistory.first {
            calendar.isDate($0.date, inSameDayAs: day(14))
        })
        #expect(record.hrvMilliseconds == 44)
        #expect(record.hrvMethod == .rmssd)
        #expect(record.nightlyLowHeartRate == 52)
        #expect(record.sources.contains("BLE 臂带"))
    }

    @Test("与同一天的 Apple SDNN 记录并存，互不覆盖对方的字段")
    func coexistsWithAppleRecord() throws {
        var state = AsterState.production
        // 先有 Apple 那条：睡眠与步数，HRV 口径是 SDNN。
        state.mergeHealthHistory(
            [
                DailyHealthRecord(
                    date: day(14),
                    sleepMinutes: 430,
                    hrvMilliseconds: 65,
                    hrvMethod: .sdnn,
                    steps: 8_000,
                    sources: ["Apple 健康"]
                ),
            ],
            calendar: calendar
        )
        state.apply(
            nightlyBand: summary(rmssd: 44),
            wakeDay: day(14),
            source: "BLE 臂带",
            calendar: calendar
        )
        let record = try #require(state.healthHistory.first {
            calendar.isDate($0.date, inSameDayAs: day(14))
        })
        // 睡眠和步数还在——臂带没有这两项，不该把它们抹掉。
        #expect(record.sleepMinutes == 430)
        #expect(record.steps == 8_000)
        // HRV 换成了臂带的值，口径**必须**跟着换成 RMSSD，
        // 否则就是拿 SDNN 的标签贴在 RMSSD 的数上。
        #expect(record.hrvMilliseconds == 44)
        #expect(record.hrvMethod == .rmssd)
        #expect(record.sources.contains("Apple 健康"))
        #expect(record.sources.contains("BLE 臂带"))
    }
}

@Suite("夜间记录会话")
struct NightlyBandSessionTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func measurement(_ rr: [Double]) -> BluetoothHeartRateMeasurement {
        BluetoothHeartRateMeasurement(
            beatsPerMinute: 60,
            energyExpendedKilojoules: nil,
            rrIntervalsSeconds: rr
        )
    }

    @Test("一包多拍按到达时刻往回铺，时间轴连续不重叠")
    func multiBeatPacketBuildsContinuousTimeline() {
        var session = RRIntervalAnalysis.Session(startedAt: start)
        let received = start.addingTimeInterval(10)
        session.append(measurement([0.8, 0.82, 0.79]), receivedAt: received)

        #expect(session.intervals.count == 3)
        // 最后一拍正好结束在通知到达的那一刻。
        #expect(abs(session.intervals.last!.at.timeIntervalSince(received)) < 0.001)
        // 第一拍的结束时刻 = 到达时刻 − 后两拍时长。
        #expect(
            abs(session.intervals[0].at.timeIntervalSince(received) + 0.82 + 0.79) < 0.001
        )
        // 严格递增。
        #expect(session.intervals[0].at < session.intervals[1].at)
        #expect(session.intervals[1].at < session.intervals[2].at)
    }

    @Test("不带 RR 的通知被忽略，不推进会话")
    func measurementsWithoutIntervalsAreIgnored() {
        var session = RRIntervalAnalysis.Session(startedAt: start)
        session.append(measurement([]), receivedAt: start.addingTimeInterval(5))
        #expect(session.intervals.isEmpty)
        #expect(session.lastBeatAt == start)
    }

    @Test("覆盖率按首末心跳算，开机后才戴上的空白不进分母")
    func coverageIgnoresLeadingGap() throws {
        // 开始记录一小时后才戴上，然后连续记录 6 小时。
        var session = RRIntervalAnalysis.Session(startedAt: start)
        let wornAt = start.addingTimeInterval(3_600)
        var cursor = wornAt
        // 6 小时 × 每包 10 拍 800ms
        for _ in 0..<2_700 {
            cursor = cursor.addingTimeInterval(8)
            session.append(
                measurement(Array(repeating: 0.8, count: 10)),
                receivedAt: cursor
            )
        }
        let summary = try #require(session.summarize())
        // 若把最初那一小时空白算进分母，覆盖率会掉到 86% 以下；
        // 这里应当接近满覆盖。
        #expect(summary.coverage > 0.95)
    }
}

@Suite("首页指标迷你条")
struct MetricSparklineTests {
    private let calendar = Calendar(identifier: .gregorian)

    private func day(_ d: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 8, day: d))!
    }

    @Test("真实历史进来后四张卡都有按最大值归一的迷你条")
    func sparklinesFillFromHistory() throws {
        var state = AsterState.production
        state.mergeHealthHistory(
            (1...10).map { d in
                DailyHealthRecord(
                    date: day(d),
                    sleepMinutes: 360 + d * 10,
                    hrvMilliseconds: 40 + d,
                    restingHeartRate: 60,
                    steps: d * 1_000,
                    activeEnergyKilocalories: 400,
                    sources: ["测试"]
                )
            },
            calendar: calendar
        )
        let steps = try #require(state.metrics.first { $0.id == .steps })
        #expect(steps.samples.count == 10)
        #expect(abs(steps.samples.last! - 1.0) < 0.001)
        #expect(abs(steps.samples.first! - 0.1) < 0.001)
        // 平稳序列画出来就是一条平线，不放大噪声。
        // 原来用静息心率验这条；它不再占首页那一行，改用同样恒定的活动消耗。
        let energy = try #require(state.metrics.first { $0.id == .activeEnergy })
        #expect(energy.samples.allSatisfy { abs($0 - 1.0) < 0.001 })
    }

    @Test("缺的天跳过而不是补 0——补 0 是在画那天睡了 0 小时")
    func missingDaysAreSkippedNotZeroFilled() throws {
        var state = AsterState.production
        state.mergeHealthHistory(
            (1...6).map { d in
                DailyHealthRecord(
                    date: day(d),
                    // 只有偶数天有睡眠。
                    sleepMinutes: d.isMultiple(of: 2) ? 400 : nil,
                    steps: 1_000,
                    sources: ["测试"]
                )
            },
            calendar: calendar
        )
        let sleep = try #require(state.metrics.first { $0.id == .sleep })
        #expect(sleep.samples.count == 3)
        #expect(!sleep.samples.contains(0))
    }

    @Test("单独一天不画迷你条——一根柱子不构成趋势")
    func singleDayDrawsNothing() throws {
        var state = AsterState.production
        state.mergeHealthHistory(
            [DailyHealthRecord(date: day(1), steps: 5_000, sources: ["测试"])],
            calendar: calendar
        )
        let steps = try #require(state.metrics.first { $0.id == .steps })
        #expect(steps.samples.isEmpty)
    }
}
