import Foundation
import Testing
@testable import AsterCore

@Suite("Mood check-ins")
struct MoodCheckInTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return calendar
    }()

    private func date(_ day: Int, hour: Int, minute: Int = 0) -> Date {
        calendar.date(
            from: DateComponents(
                year: 2026,
                month: 8,
                day: day,
                hour: hour,
                minute: minute
            )
        ) ?? Date()
    }

    @Test("the slider's continuous value lands on a labelled step")
    func sliderSnapsToStep() {
        #expect(MoodValence(closestTo: -1.4) == .unpleasant)
        #expect(MoodValence(closestTo: 0.2) == .neutral)
        #expect(MoodValence(closestTo: 1.6) == .veryPleasant)
        // 滑杆不该有「无效位置」：越界夹到两端，而不是掉回中性。
        #expect(MoodValence(closestTo: -99) == .veryUnpleasant)
        #expect(MoodValence(closestTo: 99) == .veryPleasant)
        #expect(MoodValence.allCases.allSatisfy { !$0.title.isEmpty })
    }

    @Test("only the two negative steps count as unpleasant")
    func unpleasantSteps() {
        #expect(MoodValence.allCases.filter(\.isUnpleasant) == [
            .veryUnpleasant,
            .unpleasant,
        ])
    }

    @Test("tags are de-duplicated and normalised, notes are trimmed")
    func checkInNormalisesInput() {
        let checkIn = MoodCheckIn(
            recordedAt: date(6, hour: 15),
            valence: .unpleasant,
            factors: [.sleep, .work, .sleep],
            note: "  会开了三个小时  "
        )
        // 同样两个标签换个点选顺序，存出来得是同一条记录。
        #expect(checkIn.factors == [.work, .sleep])
        #expect(checkIn.note == "会开了三个小时")
    }

    @Test("a blank note is stored as nothing, not as an empty string")
    func blankNoteBecomesNil() {
        let checkIn = MoodCheckIn(
            recordedAt: date(6, hour: 15),
            valence: .neutral,
            note: "   \n "
        )
        #expect(checkIn.note == nil)
        #expect(checkIn.timelineSubtitle == "自己记的感受")
    }

    @Test("an over-long note is cut to the limit rather than rejected")
    func longNoteIsTruncated() {
        let checkIn = MoodCheckIn(
            recordedAt: date(6, hour: 15),
            valence: .neutral,
            note: String(repeating: "累", count: 400)
        )
        #expect(checkIn.note?.count == MoodCheckIn.noteCharacterLimit)
    }

    @Test("the state keeps every check-in of a day, in order")
    func stateKeepsEveryCheckInOfADay() {
        var state = AsterState.preview
        state.addMoodCheckIn(
            MoodCheckIn(recordedAt: date(6, hour: 18), valence: .veryUnpleasant)
        )
        state.addMoodCheckIn(
            MoodCheckIn(recordedAt: date(6, hour: 9), valence: .pleasant)
        )
        #expect(state.moodCheckIns.map(\.valence) == [
            .pleasant,
            .veryUnpleasant,
        ])
    }

    @Test("removing a check-in reports whether it existed")
    func removalReportsWhetherItExisted() {
        var state = AsterState.preview
        let checkIn = MoodCheckIn(recordedAt: date(6, hour: 9), valence: .neutral)
        state.addMoodCheckIn(checkIn)
        let removed = state.removeMoodCheckIn(id: checkIn.id)
        let removedTwice = state.removeMoodCheckIn(id: checkIn.id)
        #expect(removed)
        #expect(!removedTwice)
        #expect(state.moodCheckIns.isEmpty)
    }

    @Test("the digest averages the day and quotes the latest entry")
    func digestAveragesTheDay() {
        let checkIns = [
            MoodCheckIn(recordedAt: date(6, hour: 9), valence: .pleasant),
            MoodCheckIn(
                recordedAt: date(6, hour: 16, minute: 30),
                valence: .veryUnpleasant,
                factors: [.work]
            ),
            // 昨天那条不该混进今天的平均值。
            MoodCheckIn(recordedAt: date(5, hour: 20), valence: .veryPleasant),
        ]
        let digest = MoodCheckInDigest.make(
            from: checkIns,
            day: date(6, hour: 22),
            calendar: calendar
        )
        #expect(digest.count == 2)
        #expect(digest.averageScore == -0.5)
        #expect(digest.latest?.valence == .veryUnpleasant)
        #expect(digest.title == "超烦躁")
        #expect(digest.detail.contains("16:30"))
        #expect(digest.detail.contains("今天第 2 次"))
        #expect(digest.detail.contains("工作学习"))
        #expect(digest.actionTitle == "再记一次")
    }

    @Test("an empty day asks for a check-in instead of reporting a zero")
    func emptyDayHasNoScore() {
        let digest = MoodCheckInDigest.make(
            from: [MoodCheckIn(recordedAt: date(5, hour: 20), valence: .neutral)],
            day: date(6, hour: 10),
            calendar: calendar
        )
        // 「没记录」和「记了个平和」是两回事，不能都算 0。
        #expect(digest.averageScore == nil)
        #expect(!digest.hasCheckInToday)
        #expect(digest.title == "今天还没记心情")
        #expect(digest.actionTitle == "记一下")
    }

    @Test("check-ins survive a round trip through the encoded state")
    func checkInsSurviveEncoding() throws {
        var state = AsterState.preview
        state.addMoodCheckIn(
            MoodCheckIn(
                recordedAt: date(6, hour: 9),
                valence: .unpleasant,
                factors: [.sleep],
                note: "没睡够"
            )
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let restored = try decoder.decode(
            AsterState.self,
            from: encoder.encode(state)
        )
        #expect(restored.moodCheckIns == state.moodCheckIns)
    }

    @Test("state written before this feature still decodes")
    func olderStateWithoutCheckInsDecodes() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var payload = try JSONSerialization.jsonObject(
            with: encoder.encode(AsterState.preview)
        ) as? [String: Any] ?? [:]
        payload.removeValue(forKey: "moodCheckIns")
        let restored = try decoder.decode(
            AsterState.self,
            from: JSONSerialization.data(withJSONObject: payload)
        )
        #expect(restored.moodCheckIns.isEmpty)
    }

    @Test("each check-in becomes its own timeline row that can be deleted")
    func checkInsReachTheTimeline() {
        var state = AsterState.preview
        let morning = MoodCheckIn(
            recordedAt: date(6, hour: 9),
            valence: .pleasant
        )
        let afternoon = MoodCheckIn(
            recordedAt: date(6, hour: 16),
            valence: .veryUnpleasant,
            factors: [.work],
            note: "会开了三个小时"
        )
        state.addMoodCheckIn(morning)
        state.addMoodCheckIn(afternoon)

        let rows = TimelineExperienceGenerator.make(
            state: state,
            trainingLoads: [],
            day: date(6, hour: 12),
            calendar: calendar
        )
        .filter { $0.semantic == .mood }

        #expect(rows.count == 2)
        #expect(rows.map(\.title) == ["还不错", "超烦躁"])
        #expect(rows.last?.subtitle == "工作学习 · 会开了三个小时")
        // 手记的东西不该显示成自动读数，也必须删得掉。
        #expect(rows.allSatisfy { !$0.isAutomatic })
        #expect(rows.map(\.moodCheckInID) == [morning.id, afternoon.id])
    }

    @Test("mood rows do not inflate the timeline's activity counters")
    func moodRowsStayOutOfOtherCounters() {
        var state = AsterState.preview
        state.addMoodCheckIn(
            MoodCheckIn(recordedAt: date(6, hour: 9), valence: .neutral)
        )
        let rows = TimelineExperienceGenerator.make(
            state: state,
            trainingLoads: [],
            day: date(6, hour: 12),
            calendar: calendar
        )
        // 首页与时间线的「活动 / 日程 / 饮食」计数都按 semantic 统计，
        // 记一次心情不该让其中任何一个 +1。
        #expect(!rows.contains { $0.semantic == .movement })
        #expect(!rows.contains { $0.semantic == .calendar })
        #expect(!rows.contains { $0.semantic == .meal })
    }
}
