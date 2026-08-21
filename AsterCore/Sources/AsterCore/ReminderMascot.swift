import Foundation

/// 首页右上角那只海星该摆什么姿势。
///
/// 铃铛只能说「有没有」，海星还能说「是什么事」——但前提是它说的必须是真的。
/// 所以姿势只由**未读**的那条决定：已经看过的提醒不该继续影响这张脸，
/// 否则用户读完了图标还挂着，跟当年挂着 `bell.badge` 却没有未读一样是骗人。
///
/// 返回资产名而不是视图类型：`MascotPose` 是 App 层的私有枚举，Core 不该知道
/// 它的存在。和 `MoodPalette.mascotAsset(for:)` 同一个做法。
public enum ReminderMascot {
    /// 没有未读时的样子：安静待着，不表演。
    public static let idleAsset = "MascotRest"

    /// - Parameter latestUnread: 最近一条**未读**提醒的类型。nil 表示没有未读。
    public static func asset(latestUnread: WellnessReminderKind?) -> String {
        guard let latestUnread else { return idleAsset }
        switch latestUnread {
        // 压力：这一刻用户需要的是被安抚，不是被指挥。
        case .stress: return "MascotHug"
        case .hydration: return "MascotWater"
        // 久坐和健康提示都是「起来做点什么」，指路那只。
        case .sedentary, .healthNudge: return "MascotPoint"
        case .eveningRoutine: return "MascotSleep"
        // 简报和节点都是打招呼／报喜，不是催办。
        case .dailyBriefing, .milestone: return "MascotGreet"
        }
    }

    /// 从收件箱记录里挑出该说话的那条：只看未读，取最近送达的一条。
    ///
    /// 取最近而不是取最紧急：用户刚被什么打扰过，点开铃铛最想看到的就是那件事。
    public static func latestUnreadKind(
        in reminders: [DeliveredReminder]
    ) -> WellnessReminderKind? {
        reminders
            .filter { !$0.isRead }
            .max { $0.deliveredAt < $1.deliveredAt }?
            .kind
    }

    /// 一步到位：给收件箱记录，返回该显示的资产名。
    public static func asset(for reminders: [DeliveredReminder]) -> String {
        asset(latestUnread: latestUnreadKind(in: reminders))
    }
}
