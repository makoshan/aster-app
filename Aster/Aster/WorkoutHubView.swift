import SwiftUI

struct WorkoutHubView: View {
    @EnvironmentObject private var store: AppStore
    @State private var targetMinutes: Int?
    @State private var customTargetMinutes = 30
    @State private var showCustomTarget = false

    private var recentWorkouts: [RecordedWorkout] {
        Array(store.state.workouts.suffix(4).reversed())
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                hero
                targetSelector

                recommendationCard

                VStack(alignment: .leading, spacing: 10) {
                    Text(L("workoutHub.chooseActivity"))
                        .font(.headline)
                        .foregroundStyle(Color.pulseInk)

                    // Recommended first, but nothing is hidden: every activity
                    // stays in the list, one tap away.
                    ForEach(orderedActivities, id: \.rawValue) { activity in
                        activityCard(
                            activity: activity,
                            detail: detailText(for: activity),
                            isRecommended: recommendation.isRecommended(activity)
                        )
                    }
                }

                recentSection
            }
            .padding(.horizontal, 20)
            // The root tab bar floats over this scroll view; keep the recent
            // activity section fully scrollable above it.
            .padding(.bottom, 24)
        }
        .background(Color.pulseBackground.ignoresSafeArea())
        .tint(Color.pulseBlueDark)
        .navigationBarBackButtonHidden(true)
        .sheet(isPresented: $showCustomTarget) {
            customTargetSheet
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L("workoutHub.title"))
                    .font(.title2.weight(.heavy))
                    .foregroundStyle(Color.pulseInk)
                Text(L("workoutHub.subtitle"))
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
            }

            Spacer()

            // 这是状态标识不是按钮：改成带文字的胶囊，避免做成 44pt 圆钮让用户以为可点。
            // "本地加密"的说明由下方 hero 卡片承担，这里不重复。
            Label(L("workoutHub.onDeviceBadge"), systemImage: "lock.fill")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.pulseBlueDark)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.pulseBlueSoft, in: Capsule())
                .accessibilityLabel(L("workoutHub.onDeviceAccessibility"))
        }
        .padding(.top, 8)
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(L("workoutHub.heroEyebrow"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.pulseBlueDark)
                    Text(L("workoutHub.heroTitle"))
                        .font(.system(size: 30, weight: .heavy, design: .rounded))
                        .foregroundStyle(Color.pulseInk)
                }
                Spacer()
                Image(systemName: "figure.run.circle.fill")
                    .font(.system(size: 42, weight: .medium))
                    .foregroundStyle(Color.pulseBlueDark)
            }

            HStack(spacing: 8) {
                Label(L("workoutHub.gpsTrack"), systemImage: "location.fill")
                Label(L("workoutHub.liveHeartRate"), systemImage: "heart.fill")
                Label(L("workoutHub.encryptedOnDevice"), systemImage: "lock.fill")
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Color.pulseMuted)
        }
        .padding(20)
        .background(Color.pulseBlueSoft, in: RoundedRectangle(cornerRadius: 26))
        .overlay {
            RoundedRectangle(cornerRadius: 26)
                .stroke(Color.pulseBlue.opacity(0.24))
        }
    }

    private var targetSelector: some View {
        Menu {
            Button(L("workoutHub.noReminder")) {
                targetMinutes = nil
            }
            ForEach([20, 30, 45, 60], id: \.self) { minutes in
                Button(L("workoutHub.minutesOption", "\(minutes)")) {
                    targetMinutes = minutes
                }
            }
            Divider()
            Button(L("workoutHub.custom")) {
                customTargetMinutes = targetMinutes ?? 30
                showCustomTarget = true
            }
        } label: {
            HStack(spacing: 13) {
                Image(systemName: "timer")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(Color.pulseBlueDark)
                    .frame(width: 42, height: 42)
                    .background(Color.pulseBlueSoft, in: RoundedRectangle(cornerRadius: 14))

                VStack(alignment: .leading, spacing: 3) {
                    Text(L("workoutHub.targetReminderTitle"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.pulseInk)
                    Text(targetMinutes.map { L("workoutHub.remindAtMinutes", "\($0)") } ?? L("workoutHub.notSet"))
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                }

                Spacer()
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.pulseMuted)
            }
            .padding(14)
            .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 19))
            .overlay {
                RoundedRectangle(cornerRadius: 19).stroke(Color.pulseLine)
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint(L("workoutHub.targetHint"))
    }

    private var customTargetSheet: some View {
        NavigationStack {
            VStack(spacing: 24) {
                VStack(spacing: 6) {
                    Text("\(customTargetMinutes)")
                        .font(.system(size: 64, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Color.pulseInk)
                    Text(L("workoutHub.minutesUnit"))
                        .font(.headline)
                        .foregroundStyle(Color.pulseMuted)
                }

                Stepper(
                    L("workoutHub.adjustTarget"),
                    value: $customTargetMinutes,
                    in: 5...180,
                    step: 5
                )
                .labelsHidden()

                Text(L("workoutHub.pauseNote"))
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)

                Spacer()
            }
            .padding(28)
            .background(Color.pulseBackground.ignoresSafeArea())
            .navigationTitle(L("workoutHub.customTargetTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("workoutHub.cancel")) {
                        showCustomTarget = false
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("workoutHub.set")) {
                        targetMinutes = customTargetMinutes
                        showCustomTarget = false
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private var recommendation: ExerciseRecommendation {
        ExerciseRecommender.recommend(
            readiness: ExerciseReadinessEstimator.assess(
                history: store.state.healthHistory,
                trainingLoads: store.appleTrainingLoads
            )
        )
    }

    private var orderedActivities: [WorkoutActivityKind] {
        recommendation.suggestions.map(\.activity) +
            recommendation.secondaryActivities
    }

    private func detailText(for activity: WorkoutActivityKind) -> String {
        if let suggestion = recommendation.suggestions.first(
            where: { $0.activity == activity }
        ) {
            return suggestion.reason
        }
        switch activity {
        case .outdoorRun: return L("workoutHub.detailRun")
        case .outdoorRide: return L("workoutHub.detailRide")
        case .walk: return L("workoutHub.detailWalk")
        case .breathing: return L("workoutHub.detailBreathing")
        }
    }

    private var recommendationCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.pulseMintDark)
                Text(recommendation.headline)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.pulseInk)
                Spacer()
            }

            if recommendation.evidence.isEmpty {
                Text(L("workoutHub.recommendIntro"))
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
            } else {
                // Say what the suggestion is based on; an unexplained nudge
                // reads as the app guessing.
                ForEach(recommendation.evidence.prefix(2), id: \.self) { item in
                    Text(item)
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.pulseMintSoft, in: RoundedRectangle(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20).stroke(Color.pulseLine)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func activityCard(
        activity: WorkoutActivityKind,
        detail: String,
        isRecommended: Bool
    ) -> some View {
        NavigationLink {
            if activity == .breathing {
                BreathingSessionView()
            } else {
                WorkoutView(
                    activity: activity,
                    durationTarget: targetMinutes.flatMap(WorkoutDurationTarget.init(minutes:))
                )
            }
        } label: {
            HStack(spacing: 15) {
                Image(systemName: activity.symbolName)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Color.pulseBlueDark)
                    .frame(width: 52, height: 52)
                    .background(Color.pulseBlueSoft, in: RoundedRectangle(cornerRadius: 17))

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(activity.displayName)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(Color.pulseInk)
                        if isRecommended {
                            // 同 DataSourceChoiceView：徽章锁死单行、按内容取宽。
                            // 「推荐」两个字排得下，"Recommended" 十一个字符会
                            // 被从词中间断开，断开就不再是徽章了。
                            Text(L("workoutHub.recommendedBadge"))
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(Color.pulseMintDark)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color.pulseMintSoft, in: Capsule())
                        }
                    }
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                }

                Spacer()

                Image(systemName: "arrow.right")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.pulseBlueDark)
            }
            .padding(15)
            .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 21))
            .overlay {
                RoundedRectangle(cornerRadius: 21)
                    .stroke(
                        isRecommended ? Color.pulseMint : Color.pulseLine,
                        lineWidth: isRecommended ? 1.5 : 1
                    )
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint(
            isRecommended
                ? L("workoutHub.recommendedActivityHint", activity.displayName)
                : L("workoutHub.startActivityHint", activity.displayName)
        )
    }

    @ViewBuilder
    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("workoutHub.recentTitle"))
                .font(.headline)
                .foregroundStyle(Color.pulseInk)

            if recentWorkouts.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "figure.run.square.stack")
                        .font(.title2)
                        .foregroundStyle(Color.pulseMuted)
                    Text(L("workoutHub.recentEmpty"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.pulseInk)
                    Text(L("workoutHub.recentEmptyDetail"))
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, minHeight: 128)
                .padding(16)
                .background(Color.pulseSoft, in: RoundedRectangle(cornerRadius: 20))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(recentWorkouts.enumerated()), id: \.element.id) { index, workout in
                        recentWorkoutRow(workout)
                        if index < recentWorkouts.count - 1 {
                            Divider().padding(.leading, 50)
                        }
                    }
                }
                .padding(.horizontal, 15)
                .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
                .overlay {
                    RoundedRectangle(cornerRadius: 20).stroke(Color.pulseLine)
                }
            }
        }
    }

    private func recentWorkoutRow(_ workout: RecordedWorkout) -> some View {
        HStack(spacing: 12) {
            // 用 activity 自己的图标，别再二元判断——呼吸训练会被当成骑行。
            Image(systemName: workout.activity.symbolName)
                .font(.headline)
                .foregroundStyle(Color.pulseBlueDark)
                .frame(width: 38, height: 38)
                .background(Color.pulseBlueSoft, in: RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 3) {
                Text(workout.activity.displayName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.pulseInk)
                Text(workout.endedAt.pulseFormatted(date: .abbreviated, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(Color.pulseMuted)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 3) {
                // 呼吸训练没有距离，恒为 0.00 km 只会让人以为记录坏了；
                // 这类项目直接把时长升为主数值。
                if workout.activity.tracksDistance {
                    Text(String(format: "%.2f km", workout.distanceMeters / 1_000))
                        .font(.subheadline.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(Color.pulseInk)
                    HStack(spacing: 7) {
                        Text(formatDuration(workout.activeDuration))
                        if let averageHeartRate = workout.averageHeartRateBPM {
                            Text("\(averageHeartRate) bpm")
                                .foregroundStyle(Color.pulseCoralDark)
                        }
                    }
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Color.pulseMuted)
                } else {
                    Text(formatDuration(workout.activeDuration))
                        .font(.subheadline.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(Color.pulseInk)
                    if let averageHeartRate = workout.averageHeartRateBPM {
                        Text("\(averageHeartRate) bpm")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(Color.pulseCoralDark)
                    }
                }
            }
        }
        .padding(.vertical, 12)
    }

    private func formatDuration(_ duration: TimeInterval) -> String {
        let seconds = max(0, Int(duration.rounded()))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}
