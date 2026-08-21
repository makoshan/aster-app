import Foundation
import Testing
@testable import AsterCore

@Suite("Reminder mascot")
struct ReminderMascotTests {
    private static let now = Date(timeIntervalSince1970: 1_786_115_200)

    private static func reminder(
        _ kind: WellnessReminderKind,
        minutesAgo: Int,
        read: Bool = false
    ) -> DeliveredReminder {
        let deliveredAt = now.addingTimeInterval(TimeInterval(-60 * minutesAgo))
        return DeliveredReminder(
            requestIdentifier: "\(kind.rawValue)-\(minutesAgo)",
            kind: kind,
            title: "t",
            body: "b",
            deliveredAt: deliveredAt,
            readAt: read ? deliveredAt.addingTimeInterval(30) : nil
        )
    }

    @Test("每种提醒各自的姿势", arguments: [
        (WellnessReminderKind.stress, "MascotHug"),
        (.hydration, "MascotWater"),
        (.sedentary, "MascotPoint"),
        (.healthNudge, "MascotPoint"),
        (.eveningRoutine, "MascotSleep"),
        (.dailyBriefing, "MascotGreet"),
        (.milestone, "MascotGreet"),
    ])
    func poseForKind(_ pair: (WellnessReminderKind, String)) {
        #expect(ReminderMascot.asset(latestUnread: pair.0) == pair.1)
    }

    @Test("每一种提醒都被映射到了，没有漏网的")
    func everyKindIsMapped() {
        for kind in WellnessReminderKind.allCases {
            #expect(!ReminderMascot.asset(latestUnread: kind).isEmpty)
        }
    }

    @Test("没有未读就安静待着")
    func noUnreadIsIdle() {
        #expect(ReminderMascot.asset(latestUnread: nil) == ReminderMascot.idleAsset)
        #expect(ReminderMascot.asset(for: []) == ReminderMascot.idleAsset)
    }

    @Test("读完之后不再表演——图标不能比事实活得久")
    func readRemindersStopDrivingThePose() {
        let all = [
            Self.reminder(.stress, minutesAgo: 10, read: true),
            Self.reminder(.hydration, minutesAgo: 5, read: true),
        ]
        #expect(ReminderMascot.latestUnreadKind(in: all) == nil)
        #expect(ReminderMascot.asset(for: all) == ReminderMascot.idleAsset)
    }

    @Test("多条未读时取最近送达的那条")
    func latestUnreadWins() {
        let all = [
            Self.reminder(.eveningRoutine, minutesAgo: 2),
            Self.reminder(.stress, minutesAgo: 30),
            Self.reminder(.hydration, minutesAgo: 90),
        ]
        #expect(ReminderMascot.latestUnreadKind(in: all) == .eveningRoutine)
        #expect(ReminderMascot.asset(for: all) == "MascotSleep")
    }

    @Test("已读的更近，未读的更早：说话的仍是未读那条")
    func readerRecencyDoesNotOverrideUnread() {
        let all = [
            Self.reminder(.dailyBriefing, minutesAgo: 1, read: true),
            Self.reminder(.hydration, minutesAgo: 45),
        ]
        #expect(ReminderMascot.latestUnreadKind(in: all) == .hydration)
        #expect(ReminderMascot.asset(for: all) == "MascotWater")
    }
}
