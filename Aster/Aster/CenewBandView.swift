import SwiftUI
import UIKit

struct CenewBandDetailView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject var service: CenewBandService
    @State private var showsForgetConfirmation = false
    @State private var diagnosticsExport: CenewDiagnosticsExport?
    @State private var diagnosticsFileToRemove: URL?
    @State private var diagnosticsExportFailed = false

    var body: some View {
        List {
            Section {
                LabeledContent(L("settings.cenew.status"), value: service.connectionState.label)
                if let progress = service.historyProgress,
                   let current = progress.currentItemNumber {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(
                            L(
                                "settings.cenew.syncProgress",
                                Int64(current),
                                Int64(progress.totalCount),
                                historyName(progress.currentDataType)
                            )
                        )
                        .font(.subheadline)
                        ProgressView(value: progress.fractionCompleted)
                    }
                }
                switch service.measurementState {
                case let .measuring(kind):
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(measurementName(kind))
                    }
                case let .timedOut(kind):
                    Label(
                        L("settings.cenew.measurementTimedOut", measurementMetricName(kind)),
                        systemImage: "exclamationmark.circle"
                    )
                    .foregroundStyle(.orange)
                case .idle:
                    EmptyView()
                }
                if let syncedAt = store.state.cenewBand.lastSyncedAt {
                    LabeledContent(
                        L("settings.cenew.lastSync"),
                        value: syncedAt.formatted(date: .abbreviated, time: .shortened)
                    )
                }
            } footer: {
                Text(L("settings.cenew.localOnly"))
            }

            Section(L("settings.cenew.wake.section")) {
                if let evidence = store.latestCenewWakeEvidence {
                    Label(
                        wakeEvidenceName(evidence.level),
                        systemImage: evidence.level == .activityAfterSleep
                            ? "figure.walk.motion"
                            : "sunrise"
                    )
                    LabeledContent(
                        L("settings.cenew.wake.occurredAt"),
                        value: evidence.occurredAt.formatted(
                            date: .abbreviated,
                            time: .shortened
                        )
                    )
                    if let syncedAt = store.state.cenewBand.lastSyncedAt {
                        LabeledContent(
                            L("settings.cenew.lastSync"),
                            value: syncedAt.formatted(
                                date: .abbreviated,
                                time: .shortened
                            )
                        )
                    }
                    if !evidence.isFresh(at: Date()) {
                        Label(
                            L("settings.cenew.wake.stale"),
                            systemImage: "clock.badge.exclamationmark"
                        )
                        .foregroundStyle(.orange)
                    }
                    Text(L("settings.cenew.wake.sourceNote"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Label(
                        L("settings.cenew.wake.unknown"),
                        systemImage: "questionmark.circle"
                    )
                    .foregroundStyle(.secondary)
                }
            }

            Section(L("settings.cenew.devices")) {
                if let connectedName = service.connectedDeviceName {
                    Label(connectedName, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else if service.devices.isEmpty {
                    Text(
                        service.interactionState.canStopScan
                            ? L("settings.cenew.searching")
                            : L("settings.cenew.readyToScan")
                    )
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(service.devices) { device in
                        Button {
                            service.connect(to: device.id)
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(device.name)
                                    Text(L("settings.cenew.signal", "\(device.rssi)"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "link")
                            }
                        }
                        .disabled(!service.interactionState.canStopScan)
                    }
                }

                if service.interactionState.canReconnect {
                    Button {
                        service.reconnectLastDevice()
                    } label: {
                        Label(L("settings.cenew.reconnect"), systemImage: "arrow.clockwise")
                    }
                }

                if service.interactionState.canStopScan {
                    Button(L("settings.cenew.stopScan")) {
                        service.stopScanning()
                    }
                } else if service.interactionState.canScan {
                    Button(L("settings.cenew.scan")) {
                        service.startScanning()
                    }
                }

                if service.interactionState.canDisconnect {
                    Button(L("settings.cenew.disconnect"), role: .destructive) {
                        service.disconnect()
                    }
                }
            }

            if store.state.cenewBand != .empty {
                Section(L("settings.cenew.latest")) {
                    if let battery = store.state.cenewBand.batteryPercent {
                        LabeledContent(
                            L("settings.cenew.battery"),
                            value: batteryValue(battery)
                        )
                    }
                    if let heartRate = store.state.cenewBand.latestHeartRate {
                        reading(
                            title: L("settings.cenew.heartRate"),
                            value: "\(Int(heartRate.beatsPerMinute.rounded())) bpm",
                            observedAt: heartRate.observedAt
                        )
                    }
                    if let oxygen = store.state.cenewBand.latestBloodOxygen {
                        reading(
                            title: L("settings.cenew.oxygen"),
                            value: "\(oxygen.percent)%",
                            observedAt: oxygen.observedAt
                        )
                    }
                    if let firmware = store.state.cenewBand.firmwareVersion {
                        LabeledContent(L("settings.cenew.firmware"), value: firmware)
                    }
                }
            }

            Section(L("settings.cenew.actions")) {
                Button(L("settings.cenew.sync")) { service.syncHistory() }
                    .disabled(!service.interactionState.canSync)

                if service.interactionState.canStopMeasurement {
                    Button(L("settings.cenew.stopMeasurement"), role: .destructive) {
                        service.stopMeasurement()
                    }
                } else {
                    Button(L("settings.cenew.measureHeart")) {
                        service.startHeartRateMeasurement()
                    }
                    .disabled(!service.interactionState.canMeasure)
                    Text(L("settings.cenew.stableHeartNote"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button(L("settings.cenew.measureOxygen")) {
                        service.startBloodOxygenMeasurement()
                    }
                    .disabled(!service.interactionState.canMeasure)
                }

                Button(L("settings.cenew.refreshBattery")) {
                    service.requestBattery()
                }
                .disabled(!service.interactionState.canRefreshBattery)

                Button {
                    diagnosticsExportFailed = false
                    if let url = service.prepareDiagnosticsExport(
                        firmwareVersion: store.state.cenewBand.firmwareVersion
                    ) {
                        diagnosticsFileToRemove = url
                        diagnosticsExport = CenewDiagnosticsExport(url: url)
                    } else {
                        diagnosticsExportFailed = true
                    }
                } label: {
                    Label(
                        L("settings.cenew.exportDiagnostics"),
                        systemImage: "square.and.arrow.up"
                    )
                }
                if diagnosticsExportFailed {
                    Text(L("settings.cenew.exportDiagnosticsFailed"))
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            Section(L("settings.cenew.display")) {
                Label(
                    L("settings.cenew.displayUnavailable"),
                    systemImage: "rectangle.slash"
                )
                .foregroundStyle(.secondary)
            }

            if service.hasRememberedDevice || store.state.cenewBand != .empty {
                Section {
                    Button(L("settings.cenew.forget"), role: .destructive) {
                        showsForgetConfirmation = true
                    }
                } footer: {
                    Text(L("settings.cenew.measurementNote"))
                }
            }
        }
        .navigationTitle(L("settings.cenew.title"))
        .navigationBarTitleDisplayMode(.inline)
        .alert(
            L("settings.cenew.forgetTitle"),
            isPresented: $showsForgetConfirmation
        ) {
            Button(L("settings.common.cancel"), role: .cancel) {}
            Button(L("settings.cenew.forget"), role: .destructive) {
                service.forget()
            }
        } message: {
            Text(L("settings.cenew.forgetMessage"))
        }
        .onAppear {
            service.refreshHistoryIfDue()
        }
        .onDisappear {
            service.stopScanning()
        }
        .sheet(
            item: $diagnosticsExport,
            onDismiss: removeTemporaryDiagnosticsFile
        ) { export in
            CenewDiagnosticsShareSheet(activityItems: [export.url])
        }
    }

    private func historyName(_ dataType: UInt8?) -> String {
        switch dataType {
        case CenewDataType.historicalActivity: L("settings.cenew.history.activity")
        case CenewDataType.sleep: L("settings.cenew.history.sleep")
        case CenewDataType.historicalHeartRate: L("settings.cenew.history.heart")
        case CenewDataType.historicalBloodOxygen: L("settings.cenew.history.oxygen")
        default: L("settings.cenew.history.unknown")
        }
    }

    private func measurementName(_ kind: CenewMeasurementKind) -> String {
        switch kind {
        case .heartRate: L("settings.cenew.measuringHeart")
        case .bloodOxygen: L("settings.cenew.measuringOxygen")
        }
    }

    private func wakeEvidenceName(_ level: CenewWakeEvidenceLevel) -> String {
        switch level {
        case .sleepEnded: L("settings.cenew.wake.sleepEnded")
        case .activityAfterSleep: L("settings.cenew.wake.activityAfterSleep")
        }
    }

    private func measurementMetricName(_ kind: CenewMeasurementKind) -> String {
        switch kind {
        case .heartRate: L("settings.cenew.heartRate")
        case .bloodOxygen: L("settings.cenew.oxygen")
        }
    }

    private func batteryValue(_ percent: Int) -> String {
        guard store.state.cenewBand.isCharging == true else { return "\(percent)%" }
        return L("settings.cenew.batteryCharging", Int64(percent))
    }

    private func removeTemporaryDiagnosticsFile() {
        guard let diagnosticsFileToRemove else { return }
        try? FileManager.default.removeItem(at: diagnosticsFileToRemove)
        self.diagnosticsFileToRemove = nil
    }

    @ViewBuilder
    private func reading(title: String, value: String, observedAt: Date) -> some View {
        LabeledContent {
            VStack(alignment: .trailing, spacing: 2) {
                Text(value)
                Text(observedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } label: {
            Text(title)
        }
    }
}

private struct CenewDiagnosticsExport: Identifiable {
    let id = UUID()
    let url: URL
}

private struct CenewDiagnosticsShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(
            activityItems: activityItems,
            applicationActivities: nil
        )
    }

    func updateUIViewController(
        _ uiViewController: UIActivityViewController,
        context: Context
    ) {}
}
