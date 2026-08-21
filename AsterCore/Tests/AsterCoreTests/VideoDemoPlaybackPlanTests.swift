import Testing
@testable import AsterCore

@Suite("Video demo playback")
struct VideoDemoPlaybackPlanTests {
    @Test("plays the action loop and then visits every remaining primary tab")
    func deterministicProductWalkthrough() {
        let cues = VideoDemoPlaybackPlan.cues

        #expect(cues.map(\.step) == [
            .focusAction,
            .expandAction,
            .acceptAction,
            .openTimeline,
            .openInsights,
            .openCoach,
            .openProfile,
        ])
        #expect(cues.map(\.offsetSeconds) == [0.8, 2.2, 4.0, 7.0, 10.5, 14.0, 18.0])
        #expect(zip(cues, cues.dropFirst()).allSatisfy { pair in
            pair.0.offsetSeconds < pair.1.offsetSeconds
        })
    }

    @Test("video playback flag always uses the explicit QA mock account")
    func launchConfigurationIsDebugSafe() {
        let videoDemo = VideoDemoLaunchConfiguration(
            arguments: ["Aster", "--video-demo-playback"]
        )
        let baselineLearningPreview = VideoDemoLaunchConfiguration(
            arguments: ["Aster", "--mock-baseline-learning"]
        )
        let normalLaunch = VideoDemoLaunchConfiguration(
            arguments: ["Aster"]
        )

        #expect(videoDemo.isEnabled)
        #expect(videoDemo.usesMockAccount)
        #expect(!baselineLearningPreview.isEnabled)
        #expect(baselineLearningPreview.usesMockAccount)
        #expect(baselineLearningPreview.usesBaselineLearningPreview)
        #expect(!normalLaunch.isEnabled)
        #expect(!normalLaunch.usesMockAccount)
        #expect(!normalLaunch.usesBaselineLearningPreview)
        #expect(!videoDemo.hidesMockAttribution)
        #expect(!baselineLearningPreview.hidesMockAttribution)
        #expect(!normalLaunch.hidesMockAttribution)
    }

    @Test("screenshot mode seeds mock data but drops the mock attribution chrome")
    func screenshotModeHidesAttributionOnly() {
        let screenshot = VideoDemoLaunchConfiguration(
            arguments: ["Aster", "--screenshot-mode"]
        )

        // 数据照旧要填充：截图要拍的是有数据的界面。
        #expect(screenshot.usesMockAccount)
        #expect(screenshot.hidesMockAttribution)
        // 截图模式不该顺带打开演示播放或基线学习预览。
        #expect(!screenshot.isEnabled)
        #expect(!screenshot.usesBaselineLearningPreview)

        // Release 构造时传的是空数组（AppStore.swift 的 #if DEBUG 分支），
        // 所以正式包里这个开关必须恒为 false——否则模拟数据的归属标记会被
        // 悄悄抹掉。
        let releaseLaunch = VideoDemoLaunchConfiguration(arguments: [])
        #expect(!releaseLaunch.hidesMockAttribution)
        #expect(!releaseLaunch.usesMockAccount)
    }
}
