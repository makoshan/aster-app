import SwiftUI

/// Lets the user supply the basics no wearable reports: birth date, sex, and
/// height/weight when there is no smart scale. Everything stays in the
/// encrypted local state.
struct PersonalBasicsSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var hasBirthDate = false
    @State private var birthDate = Date()
    @State private var biologicalSex: BiologicalSex = .unspecified
    @State private var heightText = ""
    @State private var weightText = ""
    @State private var bodyFatText = ""
    @State private var waistText = ""
    @State private var errorMessage: String?
    @State private var didLoad = false

    private static let earliestBirthDate = Calendar.autoupdatingCurrent.date(
        byAdding: .year,
        value: -120,
        to: Date()
    ) ?? Date.distantPast

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    // Always visible: hiding the picker behind a switch made
                    // the one field body age actually needs undiscoverable.
                    DatePicker(
                        L("basics.dob"),
                        selection: $birthDate,
                        in: Self.earliestBirthDate...Date(),
                        displayedComponents: .date
                    )
                    .onChange(of: birthDate) { _, _ in
                        hasBirthDate = true
                    }
                    if hasBirthDate {
                        Button(L("basics.clearDOB"), role: .destructive) {
                            hasBirthDate = false
                        }
                    }
                } header: {
                    Text(L("basics.dob"))
                } footer: {
                    Text(
                        hasBirthDate
                            ? L("basics.birthDateNoteSet")
                            : L("basics.birthDateNoteMissing")
                    )
                }

                Section {
                    Picker(L("basics.biologicalSex"), selection: $biologicalSex) {
                        ForEach(BiologicalSex.allCases, id: \.rawValue) { sex in
                            Text(sex.title).tag(sex)
                        }
                    }
                } footer: {
                    Text(L("basics.sexNote"))
                }

                Section {
                    LabeledContent(L("basics.height")) {
                        TextField(L("basics.centimeters"), text: $heightText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent(L("basics.weight")) {
                        TextField(L("basics.kilograms"), text: $weightText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                } footer: {
                    Text(L("basics.weightNote"))
                }

                // 体脂率只有连了 Google Health 的体脂秤才会自动进来，腰围
                // 任何设备都不测。手填的这两项和自动同步的读数一起显示在
                // 「生理指标」里。
                Section {
                    LabeledContent(L("basics.bodyFat")) {
                        TextField(L("basics.percent"), text: $bodyFatText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent(L("basics.waist")) {
                        TextField(L("basics.centimeters"), text: $waistText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                } header: {
                    Text(L("basics.bodyComposition"))
                } footer: {
                    Text(L("basics.bodyCompNote"))
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(Color.pulseCoralDark)
                    }
                }
            }
            .navigationTitle(L("basics.title"))
            .navigationBarTitleDisplayMode(.inline)
            .onAppear(perform: loadCurrentValues)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("basics.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("basics.save")) { save() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    private func loadCurrentValues() {
        guard !didLoad else { return }
        didLoad = true
        let state = store.state
        hasBirthDate = state.birthDate != nil
        birthDate = state.birthDate
            ?? Calendar.autoupdatingCurrent.date(
                byAdding: .year,
                value: -30,
                to: Date()
            )
            ?? Date()
        biologicalSex = state.biologicalSex
        if let latest = state.bodyMeasurements.last {
            heightText = latest.heightCentimeters.map {
                $0.formatted(.number.precision(.fractionLength(0)))
            } ?? ""
            weightText = latest.weightKilograms
                .formatted(.number.precision(.fractionLength(1)))
        }
        // 体脂率和腰围不是每次称重都会填，所以回填最近一次填过的值，
        // 而不是最近一次记录里的（很可能是空的）那一项。
        bodyFatText = state.bodyMeasurements
            .last { $0.bodyFatPercentage != nil }?
            .bodyFatPercentage?
            .formatted(.number.precision(.fractionLength(1))) ?? ""
        waistText = state.bodyMeasurements
            .last { $0.waistCentimeters != nil }?
            .waistCentimeters?
            .formatted(.number.precision(.fractionLength(1))) ?? ""
    }

    private func save() {
        store.updateBirthDate(hasBirthDate ? birthDate : nil)
        store.updateBiologicalSex(biologicalSex)

        let height = Double(heightText.trimmingCharacters(in: .whitespaces))
        let weight = Double(weightText.trimmingCharacters(in: .whitespaces))
        let bodyFatInput = bodyFatText.trimmingCharacters(in: .whitespaces)
        let waistInput = waistText.trimmingCharacters(in: .whitespaces)
        let bodyFat = Double(bodyFatInput)
        let waist = Double(waistInput)

        if bodyFat == nil, !bodyFatInput.isEmpty {
            errorMessage = L("basics.errorBodyFatNumber")
            return
        }
        if waist == nil, !waistInput.isEmpty {
            errorMessage = L("basics.errorWaistNumber")
            return
        }
        if let bodyFat, !(3...70).contains(bodyFat) {
            errorMessage = L("basics.errorBodyFatRange")
            return
        }
        if let waist, !(40...200).contains(waist) {
            errorMessage = L("basics.errorWaistRange")
            return
        }

        if let weight {
            guard store.recordBodyMeasurement(
                weightKilograms: weight,
                heightCentimeters: height,
                bodyFatPercentage: bodyFat,
                waistCentimeters: waist
            ) else {
                errorMessage = L("basics.errorWeightHeightRange")
                return
            }
        } else if !weightText.trimmingCharacters(in: .whitespaces).isEmpty {
            errorMessage = L("basics.errorWeightNumber")
            return
        } else if bodyFat != nil || waist != nil {
            // 一条记录以体重为锚，没有体重就没有可以挂载体脂和腰围的时间点。
            errorMessage = L("basics.errorWeightRequired")
            return
        }
        dismiss()
    }
}
