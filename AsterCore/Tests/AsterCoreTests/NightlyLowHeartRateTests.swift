import Foundation
import Testing
@testable import AsterCore

@Suite("Nightly low heart rate")
struct NightlyLowHeartRateTests {
    @Test("a single artefact cannot become the night's representative value")
    func percentileIgnoresArtefacts() {
        // 一夜 60 条读数稳定在 54–58，外加一条 31 的伪影。
        // 取最小值会给出 31，取第 5 百分位仍然落在真实分布里。
        var samples = (0..<60).map { index in
            sample(bpm: Double(54 + index % 5), minutesAfterMidnight: index * 5)
        }
        samples.append(sample(bpm: 31, minutesAfterMidnight: 130))

        guard let reading = NightlyLowHeartRate.reading(
            from: samples,
            day: day,
            calendar: calendar
        ) else {
            Issue.record("a full night of samples must produce a reading")
            return
        }

        #expect(reading.beatsPerMinute >= 54)
        #expect(reading.beatsPerMinute <= 56)
        #expect(reading.sampleCount == 61)
    }

    @Test("too few samples produce no reading instead of a shaky one")
    func sparseNightYieldsNothing() {
        let samples = (0..<8).map { index in
            sample(bpm: 55, minutesAfterMidnight: index * 20)
        }

        #expect(
            NightlyLowHeartRate.reading(
                from: samples,
                day: day,
                calendar: calendar
            ) == nil
        )
    }

    @Test("daytime samples are never used as a stand-in for the night")
    func daytimeSamplesAreNotAFallback() {
        // 整天都在采，但全在窗口之外（10:00 起）。白天读数的低位分位数
        // 只是「今天坐得最放松的一刻」，不是夜间最低心率。
        let samples = (0..<60).map { index in
            sample(bpm: 62, minutesAfterMidnight: 10 * 60 + index * 5)
        }

        #expect(
            NightlyLowHeartRate.reading(
                from: samples,
                day: day,
                calendar: calendar
            ) == nil
        )
    }

    @Test("the window reaches back into the previous evening")
    func windowCoversTheEveningBefore() {
        // 21:00 入睡的人，前半夜的样本落在前一天。窗口必须含住它们，
        // 否则早睡的用户会永远拿不到这个指标。
        let samples = (0..<40).map { index in
            sample(bpm: 53, minutesAfterMidnight: -180 + index * 4)
        }

        guard let reading = NightlyLowHeartRate.reading(
            from: samples,
            day: day,
            calendar: calendar
        ) else {
            Issue.record("evening samples belong to that night's window")
            return
        }

        #expect(reading.beatsPerMinute == 53)
        #expect(reading.sampleCount == 40)
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private var day: Date {
        calendar.date(
            from: DateComponents(year: 2027, month: 3, day: 9)
        )!
    }

    private func sample(
        bpm: Double,
        minutesAfterMidnight: Int
    ) -> HeartRateSample {
        HeartRateSample(
            beatsPerMinute: bpm,
            observedAt: calendar.startOfDay(for: day)
                .addingTimeInterval(Double(minutesAfterMidnight) * 60)
        )
    }
}
