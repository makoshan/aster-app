import SwiftUI
import UIKit

/// Haptic cues mirror the audio ones so the guide works with the phone in a
/// pocket. Modeled after Breathly's per-step vibration cue.
@MainActor
final class BreathingHaptics {
    private let phaseGenerator = UIImpactFeedbackGenerator(style: .medium)
    private let tickGenerator = UIImpactFeedbackGenerator(style: .soft)

    func prepare() {
        phaseGenerator.prepare()
        tickGenerator.prepare()
    }

    /// A firmer knock at each breathing-phase change.
    func phaseCue() {
        phaseGenerator.impactOccurred()
    }

    /// A light tick per countdown number.
    func countdownTick() {
        tickGenerator.impactOccurred(intensity: 0.7)
    }
}

/// A paced slow-breathing session: no GPS, no distance, just a timed guide
/// that saves the same local workout record every other activity does.
/// Session flow follows Breathly's staging: idle → countdown → running.
struct BreathingSessionView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private enum Stage: Equatable {
        case idle
        case countdown(Date)
        case running(Date)
    }

    private let pattern = BreathingPattern.relaxed
    @State private var audio = BreathingAudioGuide()
    @State private var haptics = BreathingHaptics()

    // Remembered across sessions: the length someone settles on is theirs.
    @AppStorage("pulse.breathing.minutes") private var storedMinutes =
        BreathingSessionDuration.defaultMinutes
    @State private var sliderMinutes = Double(BreathingSessionDuration.defaultMinutes)
    @State private var voiceEnabled = true
    @State private var ambientEnabled = true

    @State private var stage: Stage = .idle
    @State private var elapsed: TimeInterval = 0
    @State private var announcedPhase: BreathingPattern.Phase?
    @State private var announcedCountdown = 0
    @State private var savedMessage: String?

    private var isIdle: Bool { stage == .idle }

    private var isRunning: Bool {
        if case .running = stage { return true }
        return false
    }

    private var isCountingDown: Bool {
        if case .countdown = stage { return true }
        return false
    }

    private var selectedMinutes: Int {
        BreathingSessionDuration.clampedMinutes(Int(sliderMinutes.rounded()))
    }

    private var targetSeconds: TimeInterval {
        BreathingSessionDuration.seconds(minutes: selectedMinutes)
    }

    private var remaining: TimeInterval {
        max(0, targetSeconds - elapsed)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                guideCircle
                Text(pattern.rhythmText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.pulseBlueDark)

                if isIdle {
                    setupControls
                } else if isRunning {
                    stats
                }

                controls

                if let savedMessage {
                    // 保存成功仍然用薄荷：绿色在全 App 都是"成功/良好"，
                    // 蓝色只是运动模块的强调色，两者不该混用。
                    Label(savedMessage, systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.pulseMintDark)
                }

                Text(L("breathing.disclaimer"))
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(20)
        }
        .background(Color.pulseBackground.ignoresSafeArea())
        .tint(Color.pulseBlueDark)
        .navigationTitle(L("breathing.title"))
        .navigationBarTitleDisplayMode(.inline)
        .hidesRootTabBar()
        // 导航栏的返回键取的是上层 NavigationStack 的强调色（全局薄荷绿），
        // 页面自己的 .tint 管不到它，会在一屏蓝色里留一个绿按钮。
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button {
                    dismiss()
                } label: {
                    Label(L("breathing.back"), systemImage: "chevron.left")
                }
                .tint(Color.pulseBlueDark)
            }
        }
        .onAppear {
            // Restore the last chosen length; @State cannot read @AppStorage
            // at initialization time.
            sliderMinutes = Double(
                BreathingSessionDuration.clampedMinutes(storedMinutes)
            )
        }
        .onDisappear {
            // 返回上一页与切到后台一样，都保存已完成的部分：练了几分钟再
            // 退出不该静默丢弃记录。finish() 内部会处理不足 1 分钟的情况。
            if isRunning {
                finish()
            } else if isCountingDown {
                cancelCountdown()
            }
            stopEverything()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase != .active else { return }
            // Backgrounding ends the guide rather than counting phantom
            // cycles the user never breathed through.
            if isRunning {
                finish()
            } else if isCountingDown {
                cancelCountdown()
            }
        }
    }

    // MARK: - Guide

    private var guideCircle: some View {
        SwiftUI.TimelineView(
            .animation(minimumInterval: 1 / 30, paused: isIdle)
        ) { context in
            ZStack {
                // Breathly-style bloom: eight low-opacity petals that spread
                // and rotate with the breath. Everything below derives from
                // breathValue, a pure function of time.
                let breath = reduceMotion ? 0.5 : breathValue(at: context.date)
                if !reduceMotion {
                    ForEach(0..<8, id: \.self) { index in
                        petal(index: index, breath: breath)
                    }
                }
                Circle()
                    .fill(Color.pulseBlueSoft)
                    .frame(width: 250, height: 250)
                    .scaleEffect(
                        reduceMotion ? 0.85 : coreScale(breath: breath, at: context.date)
                    )
                circleContent(at: context.date)
            }
            .onChange(of: context.date) { _, date in
                advance(to: date)
            }
        }
        .frame(height: 300)
        .accessibilityLabel(circleAccessibilityLabel)
    }

    /// One of eight translucent circles fanned at 45° steps. On the inhale
    /// they rotate a half turn and drift outward; the exhale draws them home.
    private func petal(index: Int, breath: Double) -> some View {
        let angle = Double(index) * 45 + 45 + breath * 180
        let radians = angle * .pi / 180
        let distance = breath * 42
        return Circle()
            .fill(Color.pulseBlue)
            .frame(width: 150, height: 150)
            .opacity(0.10)
            .offset(
                x: cos(radians) * distance,
                y: sin(radians) * distance
            )
    }

    /// 0 = lungs empty, 1 = lungs full. Ease-in-out shaping makes the motion
    /// swell and settle the way a real breath does instead of moving linearly.
    private func breathValue(at date: Date) -> Double {
        switch stage {
        case .idle:
            return 0
        case .countdown(let start):
            // The countdown swells gently toward the first inhale's start.
            let progress = min(
                1,
                max(0, date.timeIntervalSince(start))
                    / BreathingCountdown.duration
            )
            return 0.15 * easeInOut(progress)
        case .running:
            let resolved = pattern.phase(atElapsed: currentElapsed(at: date))
            switch resolved.phase {
            case .inhale: return easeInOut(resolved.progress)
            case .hold: return 1
            case .exhale: return 1 - easeInOut(resolved.progress)
            }
        }
    }

    /// Quadratic ease-in-out, the same curve Breathly feeds every step.
    private func easeInOut(_ progress: Double) -> Double {
        let clamped = min(max(progress, 0), 1)
        return clamped < 0.5
            ? 2 * clamped * clamped
            : 1 - pow(-2 * clamped + 2, 2) / 2
    }

    @ViewBuilder
    private func circleContent(at date: Date) -> some View {
        switch stage {
        case .idle:
            Text(L("breathing.getReady"))
                .font(.title2.weight(.bold))
                .foregroundStyle(Color.pulseInk)
        case .countdown(let start):
            let number = BreathingCountdown.remaining(
                atElapsed: date.timeIntervalSince(start)
            ) ?? 1
            VStack(spacing: 6) {
                Text(L("breathing.relax"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.pulseMuted)
                Text("\(number)")
                    .font(.system(size: 56, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.pulseInk)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(
                        reduceMotion ? nil : .snappy(duration: 0.3),
                        value: number
                    )
            }
        case .running:
            // Read straight off this frame's date. Reading the `elapsed` state
            // instead left the text a frame behind the circle, because that
            // state is only written afterwards in onChange.
            let running = currentElapsed(at: date)
            let resolved = pattern.phase(atElapsed: running)
            let secondIntoPhase = pattern.secondIntoPhase(atElapsed: running)
            VStack(spacing: 2) {
                Text(resolved.phase.title)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(Color.pulseInk)
                // 像秒表一样正着数：吸气 1·2·3·4，屏息 1·2，呼气 1…6。每个数字
                // 和它那一拍同时出现，第四拍上写的就是 4 —— 数到几就是这一段
                // 已经走了几秒。倒着数 4·3·2·1 时最后一拍上写的是 1，和耳朵数
                // 出来的拍数对不上，整段就显得少一秒。
                Text("\(secondIntoPhase)")
                    .font(.system(size: 54, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.pulseInk)
                    .contentTransition(.numericText(countsDown: false))
                    .animation(
                        reduceMotion ? nil : .snappy(duration: 0.2),
                        value: secondIntoPhase
                    )
                Text(countdownText(max(0, targetSeconds - running)))
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.pulseMuted)
            }
        }
    }

    private func coreScale(breath: Double, at date: Date) -> Double {
        if case .countdown = stage {
            return 0.5 + 0.8 * breath
        }
        return 0.62 + 0.38 * breath
    }

    private var circleAccessibilityLabel: String {
        switch stage {
        case .idle:
            L("breathing.a11yNotStarted")
        case .countdown:
            L("breathing.a11yCountingDown")
        case .running:
            L("breathing.a11yRunning", pattern.phase(atElapsed: elapsed).phase.title, "\(pattern.secondIntoPhase(atElapsed: elapsed))", "\(pattern.duration(of: pattern.phase(atElapsed: elapsed).phase))", countdownText(remaining))
        }
    }

    // MARK: - Setup

    private var setupControls: some View {
        VStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(L("breathing.duration"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.pulseInk)
                    Spacer()
                    Text(L("breathing.minutesValue", "\(selectedMinutes)"))
                        .font(.subheadline.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(Color.pulseBlueDark)
                }
                Slider(
                    value: $sliderMinutes,
                    in: Double(BreathingSessionDuration.minimumMinutes)...Double(BreathingSessionDuration.maximumMinutes),
                    step: 1
                ) {
                    Text(L("breathing.duration"))
                } minimumValueLabel: {
                    Text("\(BreathingSessionDuration.minimumMinutes)")
                        .font(.caption2)
                        .foregroundStyle(Color.pulseMuted)
                } maximumValueLabel: {
                    Text("\(BreathingSessionDuration.maximumMinutes)")
                        .font(.caption2)
                        .foregroundStyle(Color.pulseMuted)
                }
                .onChange(of: sliderMinutes) { _, value in
                    storedMinutes = BreathingSessionDuration.clampedMinutes(
                        Int(value.rounded())
                    )
                }
                Text(L("breathing.aboutRounds", "\(BreathingSessionDuration.cycles(minutes: selectedMinutes, pattern: pattern))"))
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
            }

            Toggle(L("breathing.voiceGuidance"), isOn: $voiceEnabled)
                .font(.subheadline)
            Toggle(L("breathing.ambientSound"), isOn: $ambientEnabled)
                .font(.subheadline)
            // 语音优先用随 App 打包的录音，缺失时回退到系统朗读；两条路径都
            // 在本机完成。用户关心的是会不会联网，不是声音怎么产生的。
            Text(L("breathing.audioFootnote"))
                .font(.caption2)
                .foregroundStyle(Color.pulseMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .tint(Color.pulseBlueDark)
        .padding(16)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18).stroke(Color.pulseLine)
        }
    }

    private var stats: some View {
        HStack(spacing: 0) {
            statColumn(title: L("breathing.statCompleted"), value: durationText(elapsed))
            Divider().frame(height: 34)
            statColumn(
                title: L("breathing.statRounds"),
                value: "\(pattern.completedCycles(atElapsed: elapsed))"
            )
            Divider().frame(height: 34)
            statColumn(
                title: L("breathing.statRate"),
                value: L("breathing.breathsPerMinuteValue", "\(pattern.breathsPerMinute.formatted(.number.precision(.fractionLength(0))))")
            )
        }
        .padding(.vertical, 14)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18).stroke(Color.pulseLine)
        }
    }

    private func statColumn(title: String, value: String) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.headline.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(Color.pulseInk)
            Text(title)
                .font(.caption2)
                .foregroundStyle(Color.pulseMuted)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var controls: some View {
        switch stage {
        case .idle:
            Button {
                beginCountdown()
            } label: {
                Text(L("breathing.startMinutes", "\(selectedMinutes)"))
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.pulseBlue)
        case .countdown:
            Button {
                cancelCountdown()
            } label: {
                Text(L("breathing.cancel"))
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            }
            .buttonStyle(.bordered)
            .tint(Color.pulseMuted)
        case .running:
            Button {
                finish()
            } label: {
                Text(L("breathing.finishAndSave"))
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.pulseBlue)
        }
    }

    // MARK: - Session

    private func currentElapsed(at date: Date) -> TimeInterval {
        guard case .running(let start) = stage else { return 0 }
        return max(0, date.timeIntervalSince(start))
    }

    private func advance(to date: Date) {
        switch stage {
        case .idle:
            return
        case .countdown(let start):
            let countdownElapsed = date.timeIntervalSince(start)
            guard
                let number = BreathingCountdown.remaining(
                    atElapsed: countdownElapsed
                )
            else {
                beginRunning(at: date)
                return
            }
            // The countdown is visual and haptic only; spoken numbers made it
            // feel like a starting gun.
            if number != announcedCountdown {
                announcedCountdown = number
                audio.playCountdownNumber(number)
                haptics.countdownTick()
            }
        case .running(let start):
            let current = currentElapsed(at: date)
            elapsed = min(current, targetSeconds)

            let resolved = pattern.phase(atElapsed: elapsed)
            if resolved.phase != announcedPhase {
                announcedPhase = resolved.phase
                announce(
                    resolved.phase,
                    startedAt: start.addingTimeInterval(
                        pattern.elapsedAtPhaseStart(atElapsed: elapsed)
                    )
                )
            }

            if current >= targetSeconds {
                finish()
            }
        }
    }

    /// A phase begins: the spoken word over an accented downbeat, and every
    /// second of the phase batched onto the audio clock. An N-second phase
    /// gets N evenly spaced ticks of the same length, the first of them under
    /// the accent — 吸气 ●滴滴滴 → 屏住呼吸 ●滴 → 呼气 ●滴×5 — and the read-out
    /// counts 1…N along with them, so four ticks is four seconds on a
    /// stopwatch, not three and a gap.
    private func announce(
        _ phase: BreathingPattern.Phase,
        startedAt: Date
    ) {
        audio.speak(phase)
        audio.playCue(for: phase)
        audio.scheduleTicks(
            count: pattern.duration(of: phase),
            phaseStartedAt: startedAt
        )
        haptics.phaseCue()
    }

    private func beginCountdown() {
        savedMessage = nil
        elapsed = 0
        announcedPhase = nil
        announcedCountdown = 0
        audio.isVoiceEnabled = voiceEnabled
        audio.isAmbientEnabled = ambientEnabled
        audio.activateSession()
        audio.startAmbient()
        haptics.prepare()
        // A guide you have to keep tapping awake is not a guide.
        UIApplication.shared.isIdleTimerDisabled = true
        // The countdown itself is fully silent — haptic ticks and the visual
        // numerals only. The first spoken word is the first 吸气.
        stage = .countdown(Date())
    }

    private func cancelCountdown() {
        stage = .idle
        announcedCountdown = 0
        stopEverything()
    }

    private func beginRunning(at date: Date) {
        stage = .running(date)
        elapsed = 0
        // Announcing here means advance() never sees the first inhale as a
        // phase change — so it has to schedule that inhale's ticks itself.
        // Without them the very first breath of every session ran unpaced.
        announcedPhase = .inhale
        announce(.inhale, startedAt: date)
    }

    private func finish() {
        guard case .running(let startedAt) = stage else { return }
        let endedAt = Date()
        let duration = min(
            targetSeconds,
            max(0, endedAt.timeIntervalSince(startedAt))
        )
        stage = .idle
        elapsed = duration
        // Breathly's lesson: the moment the session ends must not cue another
        // breath — stop the audio, no final inhale prompt.
        stopEverything()

        // Sub-minute taps are not a session worth recording.
        guard duration >= 60 else {
            savedMessage = L("breathing.tooShort")
            return
        }
        let workout = RecordedWorkout(
            activity: .breathing,
            startedAt: startedAt,
            endedAt: startedAt.addingTimeInterval(duration),
            activeDuration: duration,
            elapsedDuration: duration,
            distanceMeters: 0,
            route: [],
            heartRateSamples: [],
            averageHeartRateBPM: nil,
            maximumHeartRateBPM: nil
        )
        savedMessage = store.saveWorkout(workout)
            ? L("breathing.savedMessage", durationText(duration))
            : L("breathing.saveFailed")
    }

    private func stopEverything() {
        audio.deactivateSession()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    /// Time already spent, rounded down: 59.6 seconds of practice is 00:59,
    /// not the 01:00 that rounding used to claim.
    private func durationText(_ interval: TimeInterval) -> String {
        clockText(max(0, interval).rounded(.down))
    }

    /// Time still to come, rounded up, so the digits change exactly on the
    /// second boundary the ticks and the phase read-out sit on. Rounding to
    /// nearest moved every change to X.5 — half a beat off the sound, which
    /// is what made the whole thing feel loose and imprecise.
    private func countdownText(_ interval: TimeInterval) -> String {
        clockText(max(0, interval).rounded(.up))
    }

    private func clockText(_ seconds: Double) -> String {
        let total = Int(seconds)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
