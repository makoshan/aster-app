import SwiftUI

/// 首页铃铛背后的提醒记录。
///
/// 通知是一次性的：锁屏上划掉就没了。这里回答的是「刚才那条到底说了
/// 什么」，所以显示的是当时真的发出去的那段文字，而不是现在重新算一遍
/// 的结论——重算出来的数字和用户当时看到的对不上。
struct ReminderInboxView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var showStretchGuide =
        ProcessInfo.processInfo.arguments.contains("--open-stretch")

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if store.reminderHistory.isEmpty {
                        emptyState
                    } else {
                        ForEach(store.reminderHistory) { reminder in
                            ReminderInboxRow(
                                reminder: reminder,
                                onStartStretch: { showStretchGuide = true },
                                onAskCoach: {
                                    store.openCoach(with: reminder.coachLaunchContext)
                                    dismiss()
                                }
                            )
                        }
                        scopeNote
                    }
                    settingsLink
                }
                .padding(16)
            }
            .background(Color.pulseBackground.ignoresSafeArea())
            .navigationTitle(L("reminder.inboxTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("reminder.done")) {
                        dismiss()
                    }
                }
            }
        }
        .onAppear {
            store.markRemindersRead()
        }
        .fullScreenCover(isPresented: $showStretchGuide) {
            NavigationStack {
                SedentaryStretchView()
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: "bell.slash")
                .font(.title2)
                .foregroundStyle(Color.pulseMuted)
                .accessibilityHidden(true)
            Text(L("reminder.emptyTitle"))
                .font(.headline)
                .foregroundStyle(Color.pulseInk)
            Text(
                store.hasAnyReminderEnabled
                    ? L("reminder.emptyBodyEnabled")
                    : L("reminder.emptyBodyDisabled")
            )
            .font(.subheadline)
            .foregroundStyle(Color.pulseMuted)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18).stroke(Color.pulseLine)
        }
    }

    /// 列表来自本机记录加系统通知中心的镜像，用户清空过通知中心就会缺一段。
    /// 与其让人以为这是完整历史，不如把口径写在这里。
    private var scopeNote: some View {
        Text(L("reminder.scopeNote", "\(ReminderInbox.retentionDays)", "\(ReminderInbox.entryLimit)"))
            .font(.caption)
            .foregroundStyle(Color.pulseMuted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }

    private var settingsLink: some View {
        Button {
            store.selectedTab = .profile
            dismiss()
        } label: {
            HStack(spacing: 8) {
                Label(L("reminder.settingsLink"), systemImage: "slider.horizontal.3")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Color.pulseMintDark)
            .padding(16)
            .background(Color.pulseMintSoft, in: RoundedRectangle(cornerRadius: 18))
        }
        .accessibilityHint(L("reminder.settingsHint"))
    }
}

private struct ReminderInboxRow: View {
    let reminder: DeliveredReminder
    let onStartStretch: () -> Void
    let onAskCoach: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: reminder.kind.symbolName)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(accentColor)
                    .frame(width: 26, height: 26)
                    .background(accentColor.opacity(0.14), in: Circle())
                    .accessibilityHidden(true)
                Text(reminder.kind.displayName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.pulseMuted)
                Spacer()
                Text(timeText)
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
                    .monospacedDigit()
            }

            Text(reminder.title)
                .font(.headline)
                .foregroundStyle(Color.pulseInk)
                .fixedSize(horizontal: false, vertical: true)

            Text(reminder.body)
                .font(.subheadline)
                .foregroundStyle(Color.pulseMuted)
                .fixedSize(horizontal: false, vertical: true)

            // 这句话是本机规则拼的，还是发到云端模型换回来的，用户有权知道。
            Text(reminder.originLabel)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.pulseMuted)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.pulseSoft, in: Capsule())

            if reminder.kind == .sedentary {
                Button(action: onStartStretch) {
                    Label(L("stretch.reminderAction"), systemImage: "figure.cooldown")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.pulseMint)
                .accessibilityHint(L("stretch.reminderActionHint"))
            }

            Button(action: onAskCoach) {
                HStack {
                    Label(
                        L("coach.context.ask"),
                        systemImage: "bubble.left.and.bubble.right"
                    )
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .accessibilityHidden(true)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.pulseMintDark)
                .padding(.top, 4)
            }
            .buttonStyle(.plain)
            .frame(minHeight: 44)
            .accessibilityLabel(L("coach.context.askReminder", reminder.title))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .stroke(reminder.isRead ? Color.pulseLine : accentColor.opacity(0.4))
        }
        .accessibilityElement(children: .contain)
    }

    /// 当天只报时刻，跨天补上日期——「14:32」在第二天早上会骗人。
    private var timeText: String {
        let stamp = reminder.deliveredAt.pulseTimeText
        guard Calendar.autoupdatingCurrent.isDateInToday(reminder.deliveredAt) else {
            let day = reminder.deliveredAt.formatted(
                .dateTime.month(.abbreviated).day()
            )
            return "\(day) \(stamp)"
        }
        return stamp
    }

    private var accentColor: Color {
        switch reminder.kind {
        case .stress: .pulseCoral
        case .hydration: .pulseBlue
        case .sedentary: .pulseAmber
        case .eveningRoutine: .pulseBlueDark
        case .healthNudge: .pulseMintDark
        case .dailyBriefing: .pulseMint
        case .milestone: .pulseMintDark
        }
    }
}

private enum SedentaryStretchAction: Int, CaseIterable {
    case skyReach, shoulderRelease, gentleLookBack

    var title: String {
        switch self {
        case .skyReach: L("stretch.action.sky.title")
        case .shoulderRelease: L("stretch.action.shoulder.title")
        case .gentleLookBack: L("stretch.action.lookBack.title")
        }
    }

    var detail: String {
        switch self {
        case .skyReach: L("stretch.action.sky.detail")
        case .shoulderRelease: L("stretch.action.shoulder.detail")
        case .gentleLookBack: L("stretch.action.lookBack.detail")
        }
    }

    var previewAccessibility: String {
        switch self {
        case .skyReach: L("stretch.action.sky.accessibility")
        case .shoulderRelease: L("stretch.action.shoulder.accessibility")
        case .gentleLookBack: L("stretch.action.lookBack.accessibility")
        }
    }
}

private struct SedentaryStretchView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var startDate: Date?
    @State private var pausedElapsed: TimeInterval =
        ProcessInfo.processInfo.arguments.contains("--stretch-raised") ? 10 : 0
    @State private var isComplete = false
    @State private var selectedAction: SedentaryStretchAction = .skyReach
    @State private var audio = BreathingAudioGuide()
    @State private var lastAudioPhase: SedentaryStretchPhase?
    @AppStorage("pulse.stretch.voice") private var soundEnabled = false

    private var hasStarted: Bool {
        startDate != nil || pausedElapsed > 0
    }

    var body: some View {
        ScrollView {
            SwiftUI.TimelineView(
                .animation(minimumInterval: 1 / 30, paused: startDate == nil)
            ) { context in
                let elapsed = elapsed(at: context.date)
                let rawLift = SedentaryStretchPlan.armLift(atElapsed: elapsed)
                let lift = reduceMotion ? (rawLift >= 0.5 ? 1.0 : 0.0) : rawLift

                VStack(spacing: 10) {
                    header(elapsed: elapsed)

                    if !hasStarted && !isComplete {
                        actionCarousel
                        breathingPrompt(elapsed: elapsed)
                        primaryButton(title: L("stretch.start"), systemImage: "play.fill") {
                            start()
                        }
                        idleOptions
                    } else {
                        activeCharacter(lift: lift, elapsed: elapsed)
                        breathingPrompt(elapsed: elapsed)
                        controls
                    }

                    safetyNote
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .onChange(of: context.date) { _, date in
                    updateAudio(at: date)
                    finishIfNeeded(at: date)
                }
            }
        }
        .background(Color.pulseBackground.ignoresSafeArea())
        .tint(Color.pulseMint)
        .onAppear(perform: selectLaunchActionIfNeeded)
        .onChange(of: soundEnabled) { _, enabled in
            if enabled, startDate != nil {
                lastAudioPhase = nil
                activateAudio()
                updateAudio(at: Date())
            } else {
                audio.deactivateSession()
            }
        }
        .onDisappear {
            audio.deactivateSession()
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L("stretch.close")) {
                    dismiss()
                }
            }
        }
    }

    private func header(elapsed: TimeInterval) -> some View {
        VStack(spacing: 6) {
            Text(L("stretch.title"))
                .font(.system(size: 32, weight: .heavy, design: .rounded))
                .foregroundStyle(Color.pulseInk)

            if hasStarted || isComplete {
                Text(isComplete ? L("stretch.complete") : timeText(elapsed: elapsed))
                    .font(.headline.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(Color.pulseMintDark)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .background(Color.pulseMintSoft, in: Capsule())
            }

            Text(L("stretch.subtitle"))
                .font(.subheadline)
                .foregroundStyle(Color.pulseMuted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private var actionCarousel: some View {
        TabView(selection: $selectedAction) {
            ForEach(SedentaryStretchAction.allCases, id: \.self) { action in
                actionCard(action)
                    .tag(action)
            }
        }
        .frame(height: 300)
        .tabViewStyle(.page(indexDisplayMode: .always))
    }

    private func actionCard(_ action: SedentaryStretchAction) -> some View {
        VStack(spacing: 6) {
            Text(action.title)
                .font(.title3.weight(.bold))
                .foregroundStyle(Color.pulseInk)

            Text(L("stretch.duration"))
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.pulseMintDark)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(Color.pulseMintSoft, in: Capsule())

            HStack(alignment: .bottom, spacing: 2) {
                poseImage(for: action, alternate: false, maxHeight: 165)
                Image(systemName: "arrow.left.and.right")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(Color.pulseMint)
                    .accessibilityHidden(true)
                poseImage(for: action, alternate: true, maxHeight: 165)
            }
            .frame(height: 175)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(action.previewAccessibility)

            Text(action.detail)
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 22)
        .background(Color.pulseSurfaceRaised, in: RoundedRectangle(cornerRadius: 24))
        .overlay {
            RoundedRectangle(cornerRadius: 24)
                .stroke(Color.pulseMint.opacity(0.45))
        }
        .padding(.horizontal, 4)
    }

    @ViewBuilder
    private func poseImage(
        for action: SedentaryStretchAction,
        alternate: Bool,
        maxHeight: CGFloat
    ) -> some View {
        switch action {
        case .skyReach:
            Image(alternate ? "StretchRaised" : "StretchRest")
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: maxHeight)
        case .shoulderRelease:
            Image("StretchShoulder")
                .resizable()
                .scaledToFit()
                .scaleEffect(x: alternate ? -1 : 1)
                .frame(maxWidth: .infinity, maxHeight: maxHeight)
        case .gentleLookBack:
            Image("StretchLookBack")
                .resizable()
                .scaledToFit()
                .scaleEffect(x: alternate ? -1 : 1)
                .frame(maxWidth: .infinity, maxHeight: maxHeight)
        }
    }

    private func activeCharacter(lift: Double, elapsed: TimeInterval) -> some View {
        VStack(spacing: 12) {
            ZStack {
                poseImage(for: selectedAction, alternate: false, maxHeight: 330)
                    .opacity(1 - lift)
                poseImage(for: selectedAction, alternate: true, maxHeight: 330)
                    .opacity(lift)
            }
            .frame(height: 330)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(phaseAccessibility(elapsed: elapsed))

            ProgressView(value: min(elapsed, SedentaryStretchPlan.duration), total: SedentaryStretchPlan.duration)
                .tint(Color.pulseMint)
                .accessibilityLabel(L("stretch.progress"))
                .accessibilityValue(L("stretch.progressValue", Int(min(elapsed, SedentaryStretchPlan.duration))))
        }
    }

    private func breathingPrompt(elapsed: TimeInterval) -> some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 20)
                .fill(Color.pulseSurfaceRaised)
                .overlay {
                    RoundedRectangle(cornerRadius: 20)
                        .stroke(Color.pulseMint.opacity(0.35))
                }

            VStack(alignment: .leading, spacing: 4) {
                Text(L("stretch.prompt.coach"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.pulseMuted)

                HStack(spacing: 0) {
                    Text(L("stretch.prompt.inhale"))
                        .foregroundStyle(Color.pulseMintDark)
                    Text(L("stretch.prompt.raise"))
                        .foregroundStyle(Color.pulseInk)
                    Text(L("stretch.prompt.separator"))
                        .foregroundStyle(Color.pulseInk)
                    Text(L("stretch.prompt.exhale"))
                        .foregroundStyle(Color.pulseBlueDark)
                    Text(L("stretch.prompt.release"))
                        .foregroundStyle(Color.pulseInk)
                }
                .font(.headline.weight(.bold))
                .minimumScaleFactor(0.72)
                .lineLimit(1)
            }
            .padding(.leading, 72)
            .padding(.trailing, 12)

            Image("MascotGreet")
                .resizable()
                .scaledToFit()
                .frame(width: 52, height: 52)
                .padding(4)
                .background(Color.pulseAmber.opacity(0.12), in: Circle())
                .shadow(color: Color.pulseAmber.opacity(0.18), radius: 12)
                .padding(.leading, 8)
                .scaleEffect(reduceMotion ? 1 : mascotBreathingScale(elapsed: elapsed))
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func mascotBreathingScale(elapsed: TimeInterval) -> CGFloat {
        let wave = (sin(elapsed * .pi / 2.5) + 1) / 2
        return CGFloat(0.98 + wave * 0.04)
    }

    private var idleOptions: some View {
        HStack {
            Button(action: pickNextAction) {
                Label(L("stretch.changeAction"), systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(.plain)

            Spacer()

            Toggle(L("stretch.sound"), isOn: $soundEnabled)
                .toggleStyle(.switch)
        }
        .font(.subheadline.weight(.semibold))
        .frame(minHeight: 44)
    }

    @ViewBuilder
    private var controls: some View {
        if isComplete {
            primaryButton(title: L("stretch.again"), systemImage: "arrow.counterclockwise") {
                start()
            }
        } else if startDate != nil {
            primaryButton(title: L("stretch.pause"), systemImage: "pause.fill") {
                pause()
            }
        } else {
            primaryButton(title: L("stretch.resume"), systemImage: "play.fill") {
                resume()
            }
        }
    }

    private func primaryButton(
        title: String,
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.headline.weight(.bold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.roundedRectangle(radius: 22))
        .tint(Color.pulseMint)
    }

    private var safetyNote: some View {
        Label(L("stretch.safety"), systemImage: "info.circle.fill")
            .font(.caption2)
            .foregroundStyle(Color.pulseMuted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 2)
    }

    private func elapsed(at date: Date) -> TimeInterval {
        guard let startDate else { return pausedElapsed }
        return min(SedentaryStretchPlan.duration, max(0, date.timeIntervalSince(startDate)))
    }

    private func timeText(elapsed: TimeInterval) -> String {
        let remaining = max(0, Int(ceil(SedentaryStretchPlan.duration - elapsed)))
        return L("stretch.secondsRemaining", remaining)
    }

    private func phaseAccessibility(elapsed: TimeInterval) -> String {
        let actionKey: String
        switch selectedAction {
        case .skyReach: actionKey = "sky"
        case .shoulderRelease: actionKey = "shoulder"
        case .gentleLookBack: actionKey = "lookBack"
        }

        return switch SedentaryStretchPlan.phase(atElapsed: elapsed) {
        case .prepare: L("stretch.phase.\(actionKey).prepare")
        case .inhale: L("stretch.phase.\(actionKey).inhale")
        case .exhale: L("stretch.phase.\(actionKey).exhale")
        case .complete: L("stretch.complete")
        }
    }

    private func pickNextAction() {
        let actions = SedentaryStretchAction.allCases
        selectedAction = actions[(selectedAction.rawValue + 1) % actions.count]
    }

    private func selectLaunchActionIfNeeded() {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--stretch-shoulder") {
            selectedAction = .shoulderRelease
        } else if arguments.contains("--stretch-lookback") {
            selectedAction = .gentleLookBack
        }
    }

    private func start() {
        pausedElapsed = 0
        isComplete = false
        startDate = Date()
        lastAudioPhase = nil
        activateAudio()
    }

    private func pause() {
        pausedElapsed = elapsed(at: Date())
        startDate = nil
        audio.deactivateSession()
    }

    private func resume() {
        guard pausedElapsed < SedentaryStretchPlan.duration else {
            start()
            return
        }
        startDate = Date().addingTimeInterval(-pausedElapsed)
        lastAudioPhase = nil
        activateAudio()
    }

    private func activateAudio() {
        guard soundEnabled else { return }
        audio.isAmbientEnabled = false
        audio.activateSession()
    }

    private func updateAudio(at date: Date) {
        guard soundEnabled, startDate != nil else { return }
        let phase = SedentaryStretchPlan.phase(atElapsed: elapsed(at: date))
        guard phase != lastAudioPhase else { return }
        lastAudioPhase = phase

        let breathingPhase: BreathingPattern.Phase
        switch phase {
        case .inhale: breathingPhase = .inhale
        case .exhale: breathingPhase = .exhale
        case .prepare, .complete: return
        }
        audio.speak(breathingPhase)
    }

    private func finishIfNeeded(at date: Date) {
        guard startDate != nil, elapsed(at: date) >= SedentaryStretchPlan.duration else {
            return
        }
        pausedElapsed = SedentaryStretchPlan.duration
        startDate = nil
        isComplete = true
        audio.deactivateSession()
    }
}
