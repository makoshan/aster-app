import SwiftUI

struct ManualEventSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var speech = SpeechInputService()
    @State private var title = ""
    @State private var subtitle = ""
    @State private var kind: TimelineKind = .movement
    @State private var timestamp: Date

    /// Set by the timeline entry point; photo capture routes into the meal
    /// recognition flow instead of a bare text event.
    private let onCaptureMeal: (() -> Void)?
    /// 心情有自己的表单（滑杆 + 标签），塞不进这里的标题/备注两栏，
    /// 所以和拍照记餐一样只在这里留个入口。
    private let onRecordMood: (() -> Void)?

    /// Defaults to the day the timeline is currently showing, not to today.
    /// Otherwise a record added while browsing an earlier day lands on today
    /// and vanishes from the screen that saved it.
    init(
        defaultDate: Date = Date(),
        onCaptureMeal: (() -> Void)? = nil,
        onRecordMood: (() -> Void)? = nil
    ) {
        _timestamp = State(initialValue: defaultDate)
        self.onCaptureMeal = onCaptureMeal
        self.onRecordMood = onRecordMood
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(L("manualEvent.contentSection")) {
                    HStack(spacing: 10) {
                        TextField(L("manualEvent.titlePlaceholder"), text: $title)
                        Button {
                            Task { await speech.toggle() }
                        } label: {
                            Image(
                                systemName: speech.isRecording
                                    ? "stop.circle.fill"
                                    : "mic.fill"
                            )
                            .foregroundStyle(
                                speech.isRecording ? Color.pulseCoralDark : Color.pulseMintDark
                            )
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(
                            speech.isRecording ? L("manualEvent.stopVoiceInput") : L("manualEvent.startVoiceInput")
                        )
                    }
                    TextField(L("manualEvent.notePlaceholder"), text: $subtitle)
                    if speech.isRecording {
                        Label(L("manualEvent.listening"), systemImage: "waveform")
                            .font(.caption)
                            .foregroundStyle(Color.pulseMintDark)
                    }
                    if let error = speech.errorMessage {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(Color.pulseCoralDark)
                    }
                }

                if let onCaptureMeal {
                    Section {
                        Button {
                            dismiss()
                            onCaptureMeal()
                        } label: {
                            Label(L("manualEvent.capMeal"), systemImage: "camera.fill")
                        }
                    } footer: {
                        Text(L("manualEvent.capMealFooter"))
                    }
                }

                if let onRecordMood {
                    Section {
                        Button {
                            dismiss()
                            onRecordMood()
                        } label: {
                            Label(L("manualEvent.recordMood"), systemImage: "face.smiling")
                        }
                    } footer: {
                        Text(L("manualEvent.recordMoodFooter"))
                    }
                }

                Section(L("manualEvent.typeTimeSection")) {
                    Picker(L("manualEvent.type"), selection: $kind) {
                        ForEach(TimelineKind.allCases, id: \.rawValue) { kind in
                            Text(kindTitle(kind)).tag(kind)
                        }
                    }
                    DatePicker(L("manualEvent.time"), selection: $timestamp, in: ...Date())
                }

                Section {
                    Text(L("manualEvent.storageFootnote"))
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                }
            }
            .navigationTitle(L("manualEvent.title"))
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: speech.transcript) { _, transcript in
                guard !transcript.isEmpty else {
                    return
                }
                title = transcript
            }
            .onDisappear {
                speech.stop()
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("manualEvent.cancel")) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("manualEvent.save")) {
                        if store.addManualEvent(
                            timestamp: timestamp,
                            kind: kind,
                            title: title,
                            subtitle: subtitle
                        ) {
                            dismiss()
                        }
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func kindTitle(_ kind: TimelineKind) -> String {
        switch kind {
        case .meal: L("manualEvent.kindMeal")
        case .calendar: L("manualEvent.kindCalendar")
        case .movement: L("manualEvent.kindMovement")
        case .caffeine: L("manualEvent.kindCaffeine")
        }
    }
}
