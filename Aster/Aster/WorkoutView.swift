import Charts
import MapKit
import SwiftUI
import UIKit

private enum WorkoutPrompt: Identifiable {
    case targetReached(minutes: Int)
    case suspectedEnd(WorkoutEndCandidate)

    var id: String {
        switch self {
        case let .targetReached(minutes):
            "target-\(minutes)"
        case let .suspectedEnd(candidate):
            "suspected-\(candidate.detectedAt.timeIntervalSince1970)"
        }
    }
}

struct WorkoutView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore
    @StateObject private var tracker: WorkoutTrackingService
    @State private var showRoute = false
    @State private var showDiscardConfirmation = false
    @State private var showHeartRateDevices = false
    @State private var didPersistWorkout = false
    @State private var workoutAnalysis: String?
    @State private var workoutAnalysisError: String?
    @State private var isAnalyzingWorkout = false
    @State private var showWorkoutUploadConfirmation = false
    @State private var activePrompt: WorkoutPrompt?

    init(
        activity: WorkoutActivityKind = .outdoorRun,
        durationTarget: WorkoutDurationTarget? = nil
    ) {
        _tracker = StateObject(
            wrappedValue: WorkoutTrackingService(
                activity: activity,
                durationTarget: durationTarget
            )
        )
    }

    var body: some View {
        ZStack {
            Color.pulseBackground
                .ignoresSafeArea()

            if tracker.phase == .finished {
                completionContent
            } else {
                activeContent
            }
        }
        // 运动模块的强调色是蓝色；不带上系统控件的话，弹出的表单和警告框
        // 会继续用全局薄荷绿，同一个流程里出现两种强调色。
        .tint(Color.pulseBlueDark)
        .navigationBarBackButtonHidden(true)
        .hidesRootTabBar()
        .onAppear {
            tracker.start()
        }
        .sheet(isPresented: $showRoute) {
            WorkoutRouteSheet(
                route: tracker.route,
                locationStatus: tracker.locationStatus
            )
        }
        .sheet(isPresented: $showHeartRateDevices) {
            HeartRateDeviceSheet(service: tracker.bluetoothHeartRateService)
        }
        .confirmationDialog(
            L("workout.endConfirmTitle"),
            isPresented: $showDiscardConfirmation,
            titleVisibility: .visible
        ) {
            Button(L("workout.discardRecord"), role: .destructive) {
                tracker.discard()
                dismiss()
            }
            Button(L("workout.resumeExercise"), role: .cancel) {}
        } message: {
            Text(L("workout.discardMessage"))
        }
        .onChange(of: tracker.targetReached) { _, reached in
            guard reached, let target = tracker.durationTarget else { return }
            playWarningFeedback()
            activePrompt = .targetReached(minutes: target.minutes)
        }
        .onChange(of: tracker.suspectedEnd) { _, candidate in
            guard let candidate else { return }
            playWarningFeedback()
            activePrompt = .suspectedEnd(candidate)
        }
        .alert(item: $activePrompt) { prompt in
            switch prompt {
            case let .targetReached(minutes):
                Alert(
                    title: Text(L("workout.targetReachedMinutes", "\(minutes)")),
                    message: Text(L("workout.targetReachedBody")),
                    primaryButton: .default(Text(L("workout.resumeExercise"))),
                    secondaryButton: .default(Text(L("workout.endAndSave"))) {
                        completeWorkout()
                    }
                )
            case let .suspectedEnd(candidate):
                Alert(
                    title: Text(L("workout.suspectedEndTitle")),
                    message: Text(suspectedEndMessage(candidate)),
                    primaryButton: .default(Text(L("workout.resumeExercise"))) {
                        tracker.continueAfterSuspectedEnd()
                    },
                    secondaryButton: .default(Text(L("workout.endAndSave"))) {
                        completeWorkout()
                    }
                )
            }
        }
        .alert(
            L("workout.uploadConfirmTitle", "\(store.aiProviderConfiguration.kind.title)"),
            isPresented: $showWorkoutUploadConfirmation
        ) {
            Button(L("workout.cancel"), role: .cancel) {}
            Button(L("workout.authorizeOnce")) {
                if let workout = tracker.completedWorkout {
                    analyzeWorkout(workout, cloudUploadApproved: true)
                }
            }
        } message: {
            Text(L("workout.uploadMessage"))
        }
    }

    private var activeContent: some View {
        VStack(spacing: 14) {
            header
            performancePanel
            statusStrip
            Spacer(minLength: 0)
            controls
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 14)
    }

    private var performancePanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label(L("workout.inProgress"), systemImage: "waveform.path.ecg")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.pulseBlueDark)
                Spacer()
                Text(durationText)
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.pulseInk)
                    .contentTransition(.numericText())
            }

            if let target = tracker.durationTarget {
                Label(targetStatusText(target), systemImage: "timer")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.pulseMuted)
                    .padding(.top, 8)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(L("workout.distance"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.pulseMuted)
                HStack(alignment: .lastTextBaseline, spacing: 8) {
                    Text(distanceText)
                        .font(.system(size: 82, weight: .heavy, design: .rounded))
                        .tracking(-3)
                        .foregroundStyle(Color.pulseInk)
                        .contentTransition(.numericText())
                    Text("KM")
                        .font(.title3.weight(.heavy))
                        .tracking(1.2)
                        .foregroundStyle(Color.pulseBlueDark)
                        .padding(.bottom, 11)
                }
            }
            .padding(.top, 26)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(L("workout.distanceAccessibility", "\(distanceText)"))

            HStack(spacing: 0) {
                performanceMetric(
                    title: primaryMetricTitle,
                    value: primaryMetricValue,
                    unit: primaryMetricUnit,
                    tint: .pulseInk
                )

                Rectangle()
                    .fill(Color.pulseBlue.opacity(0.24))
                    .frame(width: 1, height: 58)
                    .padding(.horizontal, 18)

                Button {
                    showHeartRateDevices = true
                } label: {
                    performanceMetric(
                        title: L("workout.liveHeartRate"),
                        value: tracker.currentHeartRateBPM.map(String.init) ?? "—",
                        unit: "BPM",
                        tint: .pulseCoralDark
                    )
                }
                .buttonStyle(.plain)
                .accessibilityHint(L("workout.reconnectHint"))
            }
            .padding(.top, 20)

            HStack(spacing: 7) {
                Circle()
                    .fill(tracker.currentHeartRateBPM == nil ? Color.pulseMuted : Color.pulseBlueDark)
                    .frame(width: 7, height: 7)
                Text(heartRateDetail)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Color.pulseMuted)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.top, 18)
        }
        .padding(22)
        .background(Color.pulseBlueSoft, in: RoundedRectangle(cornerRadius: 28))
        .overlay {
            RoundedRectangle(cornerRadius: 28)
                .stroke(Color.pulseBlue.opacity(0.24))
        }
        .overlay(alignment: .top) {
            RoundedRectangle(cornerRadius: 3)
                .fill(Color.pulseBlueDark)
                .frame(width: 72, height: 5)
                .padding(.top, 12)
        }
    }

    private func performanceMetric(
        title: String,
        value: String,
        unit: String,
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.pulseMuted)
            HStack(alignment: .lastTextBaseline, spacing: 5) {
                Text(value)
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(unit)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Color.pulseMuted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var header: some View {
        HStack {
            Button {
                showDiscardConfirmation = true
            } label: {
                Image(systemName: "xmark")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(Color.pulseInk)
                    .frame(width: 44, height: 44)
                    .background(Color.pulseSurface, in: Circle())
                    .overlay {
                        Circle().stroke(Color.pulseLine)
                    }
            }
            .accessibilityLabel(L("workout.closeDiscardAccessibility"))

            Spacer()

            VStack(spacing: 2) {
                Text(tracker.activity.displayName)
                    .font(.headline)
                    .foregroundStyle(Color.pulseInk)
                Label(L("workout.savedOnDeviceOnly"), systemImage: "lock.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.pulseMuted)
            }

            Spacer()

            Button {
                showRoute = true
            } label: {
                Image(systemName: "map")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(Color.pulseBlueDark)
                    .frame(width: 44, height: 44)
                    .background(Color.pulseBlueSoft, in: Circle())
            }
            .accessibilityLabel(L("workout.viewLiveRouteAccessibility"))
        }
        .padding(.top, 8)
    }

    private var statusStrip: some View {
        Button {
            showRoute = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: tracker.route.isEmpty ? "location.slash" : "location.fill")
                    .foregroundStyle(
                        tracker.route.isEmpty ? Color.pulseMuted : Color.pulseBlueDark
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text(tracker.locationStatus)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.pulseInk)
                    Text(L("workout.tapForRouteStatus"))
                        .font(.caption2)
                        .foregroundStyle(Color.pulseMuted)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.pulseMuted)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16).stroke(Color.pulseLine)
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var controls: some View {
        if tracker.phase == .paused {
            HStack(spacing: 12) {
                Button {
                    completeWorkout()
                } label: {
                    Label(L("workout.done"), systemImage: "stop.fill")
                        .font(.headline)
                        .foregroundStyle(Color.pulseCoralDark)
                        .frame(maxWidth: .infinity, minHeight: 62)
                        .background(Color.pulseCoralSoft, in: RoundedRectangle(cornerRadius: 22))
                }
                .accessibilityHint(L("workout.saveToDeviceHint"))

                Button {
                    tracker.resume()
                } label: {
                    Label(L("workout.resume"), systemImage: "play.fill")
                        .font(.headline)
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity, minHeight: 62)
                        .background(Color.pulseBlue, in: RoundedRectangle(cornerRadius: 22))
                }
            }
            .padding(.top, 12)
        } else {
            Button {
                tracker.pause()
            } label: {
                Label(L("workout.pause"), systemImage: "pause.fill")
                    .font(.headline)
                    .foregroundStyle(Color.pulseBlueDark)
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .background(Color.pulseBlueSoft, in: RoundedRectangle(cornerRadius: 24))
                    .overlay {
                        RoundedRectangle(cornerRadius: 24)
                            .stroke(Color.pulseBlue.opacity(0.24))
                    }
            }
            .padding(.top, 12)
            .accessibilityHint(L("workout.pauseHint"))
        }
    }

    private var completionContent: some View {
        Group {
            if let workout = tracker.completedWorkout {
                ScrollView {
                    VStack(spacing: 16) {
                        workoutSummaryHeader(workout)
                        WorkoutSummaryMapCard(route: workout.route)
                        workoutHeadline(workout)
                        workoutMetrics(workout)
                        WorkoutHeartRateChartCard(
                            samples: workout.heartRateSamples,
                            averageBPM: workout.averageHeartRateBPM,
                            maximumBPM: workout.maximumHeartRateBPM
                        )
                        if hasMeaningfulData(workout) {
                            workoutRecoveryCard(workout)
                            workoutAnalysisCard(workout)
                        } else {
                            insufficientDataCard
                        }
                        completionActions(workout)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 28)
                }
                .scrollIndicators(.hidden)
            } else {
                ContentUnavailableView(
                    L("workout.notFinishedTitle"),
                    systemImage: tracker.activity == .outdoorRun ? "figure.run" : "bicycle",
                    description: Text(L("workout.notFinishedBody"))
                )
            }
        }
    }

    private func workoutSummaryHeader(_ workout: RecordedWorkout) -> some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(Color.pulseInk)
                    .frame(width: 44, height: 44)
                    .background(Color.pulseSurface, in: Circle())
                    .overlay {
                        Circle().stroke(Color.pulseLine)
                    }
            }
            .accessibilityLabel(L("workout.backToExercise"))

            VStack(spacing: 2) {
                Text(L("workout.thisSession", "\(workout.activity.displayName)"))
                    .font(.headline.weight(.bold))
                    .foregroundStyle(Color.pulseInk)
                Text(
                    "\(workout.endedAt.pulseFormatted(date: .abbreviated, time: .omitted)) "
                        + workout.endedAt.pulseTimeText
                )
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
            }
            .frame(maxWidth: .infinity)

            if hasMeaningfulData(workout) {
                ShareLink(item: workoutShareText(workout)) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(Color.white)
                        .frame(width: 44, height: 44)
                        .background(Color.pulseBlue, in: Circle())
                }
                .accessibilityLabel(L("workout.shareSummaryAccessibility"))
            } else {
                // 占位保持标题居中
                Color.clear.frame(width: 44, height: 44)
            }
        }
        .padding(.top, 8)
    }

    private func workoutHeadline(_ workout: RecordedWorkout) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(workout.activity == .outdoorRun
                ? L("workout.runPerformanceHeadline")
                : L("workout.ridePerformanceHeadline"))
                .font(.caption2.weight(.black))
                .tracking(1.4)
                .foregroundStyle(Color.pulseBlueDark)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(String(format: "%.2f", workout.distanceMeters / 1_000))
                    .font(.system(size: 68, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .tracking(-2.5)
                    .foregroundStyle(Color.pulseInk)
                Text("KM")
                    .font(.title3.weight(.black))
                    .tracking(1.1)
                    .foregroundStyle(Color.pulseBlueDark)
                Spacer()
            }
            Label(
                didPersistWorkout ? L("workout.savedEncryptedOnDevice") : L("workout.previewRecord"),
                systemImage: "lock.fill"
            )
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color.pulseMuted)
        }
    }

    private func workoutMetrics(_ workout: RecordedWorkout) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                summaryMetric(
                    title: L("workout.activeTime"),
                    value: formatDuration(workout.activeDuration),
                    unit: "",
                    tint: .pulseInk
                )
                sportDivider(vertical: true)
                summaryMetric(
                    title: workout.activity == .outdoorRun ? L("workout.averagePace") : L("workout.averageSpeed"),
                    value: workout.activity == .outdoorRun
                        ? formatPace(workout.averagePaceSecondsPerKilometer)
                        : formatSpeed(workout.averageSpeedKilometersPerHour),
                    unit: workout.activity == .outdoorRun ? "/KM" : "KM/H",
                    tint: .pulseInk
                )
            }
            sportDivider(vertical: false)
            HStack(spacing: 0) {
                summaryMetric(
                    title: L("workout.averageHeartRate"),
                    value: workout.averageHeartRateBPM.map(String.init) ?? "—",
                    unit: workout.averageHeartRateBPM == nil ? L("workout.notRecorded") : "BPM",
                    tint: .pulseCoralDark
                )
                sportDivider(vertical: true)
                summaryMetric(
                    title: L("workout.maximumHeartRate"),
                    value: workout.maximumHeartRateBPM.map(String.init) ?? "—",
                    unit: workout.maximumHeartRateBPM == nil ? L("workout.notRecorded") : "BPM",
                    tint: .pulseCoralDark
                )
            }
        }
        .padding(.horizontal, 4)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 24))
        .overlay {
            RoundedRectangle(cornerRadius: 24)
                .stroke(Color.pulseLine)
        }
    }

    private func summaryMetric(
        title: String,
        value: String,
        unit: String,
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.pulseMuted)
            HStack(alignment: .lastTextBaseline, spacing: 5) {
                Text(value)
                    .font(.system(size: 30, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.caption2.weight(.black))
                        .foregroundStyle(Color.pulseMuted)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity, minHeight: 102, alignment: .leading)
    }

    @ViewBuilder
    private func sportDivider(vertical: Bool) -> some View {
        if vertical {
            Rectangle()
                .fill(Color.pulseLine)
                .frame(width: 1, height: 70)
        } else {
            Rectangle()
                .fill(Color.pulseLine)
                .frame(height: 1)
                .padding(.horizontal, 14)
        }
    }

    private func workoutAnalysisCard(_ workout: RecordedWorkout) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(L("workout.reviewTitle"), systemImage: "sparkles")
                .font(.headline)
                .foregroundStyle(Color.pulseInk)

            if let workoutAnalysis {
                Text(workoutAnalysis)
                    .font(.subheadline)
                    .foregroundStyle(Color.pulseInk)
                    .lineSpacing(4)
            } else if let workoutAnalysisError {
                Text(workoutAnalysisError)
                    .font(.subheadline)
                    .foregroundStyle(Color.pulseCoralDark)
            } else {
                Text(workout.activity == .outdoorRun
                    ? L("workout.reviewRunDescription")
                    : L("workout.reviewRideDescription"))
                    .font(.subheadline)
                    .foregroundStyle(Color.pulseMuted)
                    .lineSpacing(3)
            }

            Button {
                if store.aiProviderConfiguration.kind == .local {
                    analyzeWorkout(workout)
                } else {
                    showWorkoutUploadConfirmation = true
                }
            } label: {
                HStack {
                    if isAnalyzingWorkout {
                        ProgressView()
                            .tint(Color.white)
                    } else {
                        Image(systemName: "wand.and.stars")
                    }
                    Text(workoutAnalysis == nil ? L("workout.reviewWithModel") : L("workout.reanalyze"))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(Color.pulseBlue, in: RoundedRectangle(cornerRadius: 15))
            }
            .disabled(isAnalyzingWorkout)
        }
        .padding(16)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 22))
        .overlay {
            RoundedRectangle(cornerRadius: 22)
                .stroke(Color.pulseLine)
        }
    }

    /// 没有距离也没有心率的记录（例如刚开始就结束），不足以支撑恢复建议或
    /// AI 复盘，也不适合作为"成绩"分享出去。
    private func hasMeaningfulData(_ workout: RecordedWorkout) -> Bool {
        workout.distanceMeters >= 50 || !workout.heartRateSamples.isEmpty
    }

    private var insufficientDataCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(L("workout.noValidDataTitle"), systemImage: "exclamationmark.circle")
                .font(.headline)
                .foregroundStyle(Color.pulseInk)
            Text(L("workout.noValidDataBody"))
                .font(.subheadline)
                .foregroundStyle(Color.pulseInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 22))
        .overlay {
            RoundedRectangle(cornerRadius: 22)
                .stroke(Color.pulseLine)
        }
    }

    private func workoutRecoveryCard(_ workout: RecordedWorkout) -> some View {
        let appleSample = matchingAppleTrainingLoad(for: workout)
        let dailyLoad = DailyLoadEstimator.assess(history: store.state.healthHistory)
        let estimate = WorkoutRecoveryEstimator.estimate(
            workout: workout,
            effortScore: appleSample?.effortScore,
            dailyLoad: dailyLoad.level
        )

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(L("workout.recoveryWindowTitle"), systemImage: "clock.arrow.circlepath")
                    .font(.headline)
                    .foregroundStyle(Color.pulseInk)
                Spacer()
                Text(estimate.confidence.title)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Color.pulseBlueDark)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.pulseBlueSoft, in: Capsule())
            }

            Text(estimate.windowText)
                .font(.system(size: 34, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.pulseBlueDark)

            Text(estimate.guidance)
                .font(.subheadline)
                .foregroundStyle(Color.pulseInk)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(Array(estimate.evidence.prefix(2).enumerated()), id: \.offset) { _, item in
                Label(item, systemImage: "checkmark.circle")
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(L("workout.recoveryDisclaimer"))
                .font(.caption2)
                .foregroundStyle(Color.pulseMuted)
        }
        .padding(16)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 22))
        .overlay {
            RoundedRectangle(cornerRadius: 22)
                .stroke(Color.pulseLine)
        }
        .accessibilityElement(children: .combine)
    }

    private func matchingAppleTrainingLoad(
        for workout: RecordedWorkout
    ) -> TrainingLoadSample? {
        store.appleTrainingLoads.min {
            abs($0.endedAt.timeIntervalSince(workout.endedAt)) <
                abs($1.endedAt.timeIntervalSince(workout.endedAt))
        }.flatMap { candidate in
            let endDelta = abs(candidate.endedAt.timeIntervalSince(workout.endedAt))
            let durationDelta = abs(
                Double(candidate.durationMinutes) - workout.activeDuration / 60
            )
            return endDelta <= 15 * 60 && durationDelta <= 5 ? candidate : nil
        }
    }

    private func completionActions(_ workout: RecordedWorkout) -> some View {
        VStack(spacing: 10) {
            // 空记录没有可分享的成绩，不邀请用户把 0.00 公里发出去。
            if hasMeaningfulData(workout) {
                ShareLink(item: workoutShareText(workout)) {
                    Label(L("workout.shareThisResult"), systemImage: "square.and.arrow.up")
                        .font(.headline)
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(
                            Color.pulseBlue,
                            in: RoundedRectangle(cornerRadius: 19)
                        )
                }
            }

            Button(L("workout.backToExercise")) {
                dismiss()
            }
            .font(.headline)
            .foregroundStyle(Color.pulseInk)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
            .overlay {
                RoundedRectangle(cornerRadius: 20)
                    .stroke(Color.pulseLine)
            }
        }
        .padding(.top, 2)
    }

    private func completeWorkout() {
        guard let workout = tracker.finish() else {
            return
        }
        didPersistWorkout = store.saveWorkout(workout)
        playCompletionFeedback(
            WorkoutCompletionFeedback.forPersistence(succeeded: didPersistWorkout)
        )
    }

    private func playCompletionFeedback(_ feedback: WorkoutCompletionFeedback) {
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        switch feedback {
        case .success:
            generator.notificationOccurred(.success)
        case .error:
            generator.notificationOccurred(.error)
        }
    }

    private func playWarningFeedback() {
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(.warning)
    }

    private func targetStatusText(_ target: WorkoutDurationTarget) -> String {
        if tracker.targetReached {
            return L("workout.targetReachedStatus", "\(target.minutes)")
        }
        return L(
            "workout.targetRemainingStatus",
            "\(target.minutes)",
            "\(formatDuration(tracker.targetRemaining ?? 0))"
        )
    }

    private func suspectedEndMessage(_ candidate: WorkoutEndCandidate) -> String {
        switch candidate.reason {
        case .stationary:
            L("workout.suspectedEndStationary")
        case .heartRateCooldown:
            L("workout.suspectedEndCooldown")
        }
    }

    private var distanceText: String {
        String(format: "%.2f", tracker.distanceMeters / 1_000)
    }

    private var durationText: String {
        formatDuration(tracker.activeDuration)
    }

    private func formatDuration(_ duration: TimeInterval) -> String {
        let totalSeconds = max(0, Int(duration.rounded(.down)))
        let hours = totalSeconds / 3_600
        let minutes = (totalSeconds % 3_600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%02d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    private func formatPace(_ pace: Double?) -> String {
        guard let pace, pace.isFinite, pace > 0, pace < 3_600 else {
            return "—"
        }
        let seconds = Int(pace.rounded())
        return String(format: "%d'%02d\"", seconds / 60, seconds % 60)
    }

    private func formatSpeed(_ speed: Double?) -> String {
        guard let speed, speed.isFinite, speed > 0 else {
            return "—"
        }
        return String(format: "%.1f", speed)
    }

    private func workoutShareText(_ workout: RecordedWorkout) -> String {
        let averageHeartRate = workout.averageHeartRateBPM
            .map { L("workout.shareAverageHeartRate", "\($0)") }
            ?? L("workout.shareNoHeartRate")
        let primaryMetric = workout.activity == .outdoorRun
            ? L("workout.shareAveragePace", "\(formatPace(workout.averagePaceSecondsPerKilometer))")
            : L("workout.shareAverageSpeed", "\(formatSpeed(workout.averageSpeedKilometersPerHour))")
        return L(
            "workout.shareTemplate",
            "\(workout.activity.displayName)",
            "\(String(format: "%.2f", workout.distanceMeters / 1_000))",
            "\(formatDuration(workout.activeDuration))",
            "\(primaryMetric)",
            "\(averageHeartRate)"
        )
    }

    private func analyzeWorkout(
        _ workout: RecordedWorkout,
        cloudUploadApproved: Bool = false
    ) {
        workoutAnalysisError = nil
        isAnalyzingWorkout = true
        Task {
            do {
                workoutAnalysis = try await store.analyzeWorkout(
                    workout,
                    cloudUploadApproved: cloudUploadApproved
                )
            } catch {
                workoutAnalysisError = error.localizedDescription
            }
            isAnalyzingWorkout = false
        }
    }

    private var primaryMetricTitle: String {
        switch tracker.activity.primaryMetric {
        case .pace: L("workout.averagePace")
        case .speed: L("workout.averageSpeed")
        case .duration: L("workout.duration")
        }
    }

    private var primaryMetricValue: String {
        switch tracker.activity.primaryMetric {
        case .pace:
            return formatPace(tracker.averagePaceSecondsPerKilometer)
        case .speed:
            return formatSpeed(tracker.averageSpeedKilometersPerHour)
        case .duration:
            // Distance-free activities use the dedicated session screens; this
            // keeps the shared tracker view total rather than blank.
            let total = Int(tracker.activeDuration.rounded())
            return String(format: "%02d:%02d", total / 60, total % 60)
        }
    }

    private var primaryMetricUnit: String {
        switch tracker.activity.primaryMetric {
        case .pace: "/KM"
        case .speed: "KM/H"
        case .duration: "MIN"
        }
    }

    private var heartRateDetail: String {
        guard let source = tracker.currentHeartRateSource else {
            return tracker.heartRateFreshnessText
        }
        return "\(source.displayName) · \(tracker.heartRateFreshnessText)"
    }
}

private struct HeartRateDeviceSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var service: BluetoothHeartRateService

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(service.connectionState.label)
                                .font(.subheadline.weight(.semibold))
                            Text(L("workout.bluetoothOnlyNote"))
                                .font(.caption)
                                .foregroundStyle(Color.pulseMuted)
                        }
                    } icon: {
                        Image(systemName: "heart.circle.fill")
                            .foregroundStyle(Color.pulseCoralDark)
                    }
                } header: {
                    Text(L("workout.liveHeartRate"))
                } footer: {
                    Text(L("workout.heartRateFooter"))
                }

                Section(L("workout.nearbyDevices")) {
                    if service.devices.isEmpty {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text(L("workout.searchingDevices"))
                                .foregroundStyle(Color.pulseMuted)
                        }
                    } else {
                        ForEach(service.devices) { device in
                            Button {
                                service.connect(to: device.id)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(device.name)
                                            .foregroundStyle(Color.pulseInk)
                                        Text(L("workout.signalStrength", "\(device.rssi)"))
                                            .font(.caption)
                                            .foregroundStyle(Color.pulseMuted)
                                    }
                                    Spacer()
                                    if case let .connected(name) = service.connectionState,
                                       name == device.name
                                    {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(Color.pulseMintDark)
                                    } else {
                                        Image(systemName: "chevron.right")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(Color.pulseMuted)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(L("workout.connectHeartRateDevice"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("workout.close")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("workout.rescan")) { service.rescan() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            if service.connectionState == .idle {
                service.startScanning()
            }
        }
    }
}

private struct WorkoutSummaryMapCard: View {
    let route: [WorkoutRoutePoint]

    private var coordinates: [CLLocationCoordinate2D] {
        route.map {
            CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
        }
    }

    private var cameraPosition: MapCameraPosition {
        guard !coordinates.isEmpty else {
            return .automatic
        }
        let latitudes = coordinates.map(\.latitude)
        let longitudes = coordinates.map(\.longitude)
        guard
            let minimumLatitude = latitudes.min(),
            let maximumLatitude = latitudes.max(),
            let minimumLongitude = longitudes.min(),
            let maximumLongitude = longitudes.max()
        else {
            return .automatic
        }
        let center = CLLocationCoordinate2D(
            latitude: (minimumLatitude + maximumLatitude) / 2,
            longitude: (minimumLongitude + maximumLongitude) / 2
        )
        return .region(
            MKCoordinateRegion(
                center: center,
                span: MKCoordinateSpan(
                    latitudeDelta: max((maximumLatitude - minimumLatitude) * 1.55, 0.0022),
                    longitudeDelta: max((maximumLongitude - minimumLongitude) * 1.55, 0.0022)
                )
            )
        )
    }

    var body: some View {
        Group {
            if coordinates.isEmpty {
                VStack(spacing: 9) {
                    Image(systemName: "location.slash")
                        .font(.title2)
                    Text(L("workout.noGPSRouteThisTime"))
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(Color.pulseMuted)
                .frame(maxWidth: .infinity, minHeight: 212)
                .background(Color.pulseSoft)
            } else {
                Map(initialPosition: cameraPosition) {
                    MapPolyline(coordinates: coordinates)
                        .stroke(Color.pulseBlueDark, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    if let first = coordinates.first {
                        Marker(L("workout.mapStart"), systemImage: "figure.run", coordinate: first)
                            .tint(Color.pulseMintDark)
                    }
                    if let last = coordinates.last, coordinates.count > 1 {
                        Marker(L("workout.mapEnd"), systemImage: "flag.checkered", coordinate: last)
                            .tint(Color.pulseBlueDark)
                    }
                }
                .mapStyle(.standard(elevation: .flat, emphasis: .muted))
                .mapControlVisibility(.hidden)
                .allowsHitTesting(false)
            }
        }
        .frame(height: 212)
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .overlay {
            RoundedRectangle(cornerRadius: 24)
                .stroke(Color.pulseLine)
        }
        .accessibilityLabel(coordinates.isEmpty ? L("workout.noGPSRouteAccessibility") : L("workout.gpsRouteAccessibility"))
    }
}

private struct WorkoutHeartRateChartCard: View {
    let samples: [WorkoutHeartRateSample]
    let averageBPM: Int?
    let maximumBPM: Int?

    private var domain: ClosedRange<Double> {
        let values = samples.map(\.beatsPerMinute)
        let minimum = max(30, (values.min() ?? 60) - 12)
        let maximum = min(320, (values.max() ?? 160) + 12)
        return minimum...max(minimum + 20, maximum)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("workout.heartRate"))
                    .font(.headline.weight(.bold))
                    .foregroundStyle(Color.pulseInk)
                Spacer()
                if let averageBPM {
                    Text(L("workout.chartAverage", "\(averageBPM)"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.pulseCoralDark)
                }
                if let maximumBPM {
                    Text(L("workout.chartMaximum", "\(maximumBPM)"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.pulseMuted)
                }
            }

            if samples.count >= 2 {
                Chart(samples, id: \.timestamp) { sample in
                    LineMark(
                        x: .value(L("workout.chartTime"), sample.timestamp),
                        y: .value(L("workout.heartRate"), sample.beatsPerMinute)
                    )
                    .foregroundStyle(Color.pulseCoralDark)
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                }
                .chartYScale(domain: domain)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                        AxisGridLine().foregroundStyle(Color.pulseLine)
                        AxisValueLabel(format: .dateTime.hour().minute())
                            .foregroundStyle(Color.pulseMuted)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                            .foregroundStyle(Color.pulseLine)
                        AxisValueLabel()
                            .foregroundStyle(Color.pulseMuted)
                    }
                }
                .frame(height: 176)
                Text(L("workout.heartRateSampleSource"))
                    .font(.caption2)
                    .foregroundStyle(Color.pulseMuted)
            } else {
                ContentUnavailableView(
                    L("workout.noHeartRateSamplesTitle"),
                    systemImage: "heart.slash",
                    description: Text(L("workout.noHeartRateSamplesBody"))
                )
                .foregroundStyle(Color.pulseMuted)
                .frame(maxWidth: .infinity, minHeight: 158)
            }
        }
        .padding(16)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 22))
        .overlay {
            RoundedRectangle(cornerRadius: 22)
                .stroke(Color.pulseLine)
        }
    }
}

private struct WorkoutRouteSheet: View {
    @Environment(\.dismiss) private var dismiss
    let route: [WorkoutRoutePoint]
    let locationStatus: String

    private var coordinates: [CLLocationCoordinate2D] {
        route.map {
            CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
        }
    }

    private var cameraPosition: MapCameraPosition {
        guard let first = coordinates.first else {
            return .automatic
        }
        return .region(
            MKCoordinateRegion(
                center: first,
                span: MKCoordinateSpan(latitudeDelta: 0.008, longitudeDelta: 0.008)
            )
        )
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if coordinates.isEmpty {
                    ContentUnavailableView(
                        L("workout.noRouteYet"),
                        systemImage: "location.slash",
                        description: Text(locationStatus)
                    )
                } else {
                    // 和完成页的轨迹卡用同一套配色：起点薄荷、当前位置蓝、
                    // 轨迹线蓝，同一次跑步的两张地图不该长得不一样。
                    Map(initialPosition: cameraPosition) {
                        MapPolyline(coordinates: coordinates)
                            .stroke(
                                Color.pulseBlueDark,
                                style: StrokeStyle(lineWidth: 6, lineCap: .round)
                            )
                        if let first = coordinates.first {
                            Marker(L("workout.mapStart"), systemImage: "figure.run", coordinate: first)
                                .tint(Color.pulseMintDark)
                        }
                        if let last = coordinates.last, coordinates.count > 1 {
                            Marker(L("workout.currentLocation"), systemImage: "location.fill", coordinate: last)
                                .tint(Color.pulseBlueDark)
                        }
                    }
                    .mapStyle(.standard(elevation: .flat, emphasis: .muted))

                    Label(locationStatus, systemImage: "location.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.pulseMuted)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.pulseSurface)
                }
            }
            .navigationTitle(L("workout.liveRouteTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("workout.done")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
