import SwiftUI
import UIKit

extension Color {
    static let pulseInk = adaptive(
        light: rgb(16, 33, 58),
        dark: rgb(238, 244, 252)
    )
    static let pulseMuted = adaptive(
        light: rgb(104, 117, 138),
        dark: rgb(162, 176, 196)
    )
    static let pulseLine = adaptive(
        light: rgb(232, 237, 242),
        dark: rgb(46, 59, 77)
    )
    static let pulseBackground = adaptive(
        light: rgb(252, 253, 253),
        dark: rgb(8, 13, 23)
    )
    static let pulseSoft = adaptive(
        light: rgb(247, 250, 249),
        dark: rgb(11, 18, 30)
    )
    static let pulseSurface = adaptive(
        light: rgb(255, 255, 255),
        dark: rgb(20, 29, 43)
    )
    static let pulseSurfaceRaised = adaptive(
        light: rgb(255, 255, 255),
        dark: rgb(27, 38, 55)
    )
    static let pulseMint = Color(red: 16 / 255, green: 201 / 255, blue: 141 / 255)
    static let pulseMintDark = adaptive(
        light: rgb(0, 126, 88),
        dark: rgb(66, 225, 171)
    )
    static let pulseMintSoft = adaptive(
        light: rgb(234, 250, 244),
        dark: rgb(16, 57, 46)
    )
    static let pulseBlue = Color(red: 58 / 255, green: 132 / 255, blue: 247 / 255)
    static let pulseBlueDark = adaptive(
        light: rgb(41, 99, 196),
        dark: rgb(115, 166, 255)
    )
    static let pulseBlueSoft = adaptive(
        light: rgb(235, 244, 255),
        dark: rgb(22, 43, 75)
    )
    static let pulseAmber = Color(red: 245 / 255, green: 158 / 255, blue: 11 / 255)
    static let pulseAmberDark = adaptive(
        light: rgb(190, 111, 0),
        dark: rgb(255, 190, 73)
    )
    static let pulseAmberSoft = adaptive(
        light: rgb(255, 247, 230),
        dark: rgb(65, 46, 17)
    )
    static let pulseCoral = Color(red: 239 / 255, green: 102 / 255, blue: 114 / 255)
    static let pulseCoralDark = adaptive(
        light: rgb(190, 71, 85),
        dark: rgb(255, 137, 148)
    )
    static let pulseCoralSoft = adaptive(
        light: rgb(255, 237, 240),
        dark: rgb(67, 31, 39)
    )
    private static func adaptive(light: UIColor, dark: UIColor) -> Color {
        Color(
            UIColor { traits in
                traits.userInterfaceStyle == .dark ? dark : light
            }
        )
    }

    private static func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> UIColor {
        UIColor(
            red: red / 255,
            green: green / 255,
            blue: blue / 255,
            alpha: 1
        )
    }
}

extension Date {
    /// 不缓存成 `static let`：切语言后 12/24 小时制要跟着变，缓存下来的
    /// formatter 会一直用旧 locale。
    private static var pulseTimeFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = LocalizationStore.shared.locale
        // `j` 让系统按 locale 选 12 或 24 小时制。写死 `HH` 的话英文用户看到的
        // 是 `19:30` 而不是 `7:30 PM`。
        formatter.setLocalizedDateFormatFromTemplate("jmm")
        return formatter
    }

    /// 全 App 统一的"仅时间"显示，与时间线页保持一致；小时制跟随界面语言。
    var pulseTimeText: String {
        Self.pulseTimeFormatter.string(from: self)
    }
}

/// 设计 token 的唯一入口。
///
/// 页面代码不再写裸数值：同一个"卡片内边距"散落成 12/13/14 之后，
/// 想统一调一次密度就得逐页找。规范正本见 `docs/design-system/README.md`。
enum PulseDesignSystem {
    /// 间距尺度。只有这六档——出现第七个值说明该复用而不是新增。
    enum Spacing {
        /// 紧邻元素（图标与其文字）
        static let xs: CGFloat = 4
        /// 同一组内的行间距
        static let sm: CGFloat = 8
        /// 卡片内元素之间
        static let md: CGFloat = 12
        /// 卡片内边距、卡片与屏幕左右留白、卡片之间
        static let lg: CGFloat = 16
        /// 分区之间
        static let xl: CGFloat = 20
        /// 页面上下留白
        static let xxl: CGFloat = 24
    }

    /// 圆角尺度。按"这东西有多大"选，不按页面选。
    enum Radius {
        /// 控件：按钮、输入框、小徽章
        static let control: CGFloat = 8
        /// 行内卡：列表里的一行、指标行
        static let inlineCard: CGFloat = 14
        /// 页面卡：首页那几张主卡
        static let card: CGFloat = 18
        /// 胶囊：根导航栏、chip
        static let pill: CGFloat = 30
    }
}

extension PulseDesignSystem {
    /// 图标按语义域取，不按页面取。
    ///
    /// 同一个指标在首页、授权页、详情页必须是同一个图标——授权页原来
    /// 把所有 Google Health 指标画成同一个柱状图，用户在勾选清单里
    /// 分不出哪行是哪项。
    enum Icon {
        static func googleHealthMetric(id: String) -> String {
            switch id {
            case "weight": "scalemass"
            case "height": "ruler"
            case "body-fat": "percent"
            case "blood-glucose": "cross.vial"
            case "daily-oxygen-saturation",
                "oxygen-saturation":
                "lungs.fill"
            case "daily-respiratory-rate",
                "respiratory-rate-sleep-summary":
                "wind"
            case "heart-rate",
                "daily-heart-rate-zones",
                "time-in-heart-rate-zone":
                "heart.fill"
            case "daily-heart-rate-variability",
                "heart-rate-variability":
                "waveform.path.ecg"
            case "daily-resting-heart-rate": "heart.text.square"
            case "sleep": "bed.double.fill"
            case "steps": "figure.walk"
            case "vo2-max",
                "daily-vo2-max",
                "run-vo2-max":
                "figure.run"
            case "exercise": "figure.strengthtraining.traditional"
            case "distance": "location.fill"
            case "floors": "stairs"
            case "altitude": "mountain.2.fill"
            case "active-energy-burned",
                "total-calories",
                "calories-in-heart-rate-zone":
                "flame.fill"
            case "active-minutes",
                "active-zone-minutes":
                "bolt.fill"
            case "activity-level": "figure.stand"
            case "sedentary-period": "chair.lounge.fill"
            case "swim-lengths-data": "figure.pool.swim"
            case "hydration-log": "drop.fill"
            case "nutrition-log",
                "food",
                "food-measurement-unit":
                "fork.knife"
            case "electrocardiogram": "waveform.path.ecg.rectangle"
            case "irregular-rhythm-notification": "bolt.heart.fill"
            default: "chart.xyaxis.line"
            }
        }
    }
}
