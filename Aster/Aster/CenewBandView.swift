import SwiftUI

struct CenewBandDetailView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject var service: CenewBandService
    @State private var showsForgetConfirmation = false

    var body: some View {
        List {
            Section {
                LabeledContent(L("settings.cenew.status"), value: service.connectionState.label)
                if let syncedAt = store.state.cenewBand.lastSyncedAt {
                    LabeledContent(
                        L("settings.cenew.lastSync"),
                        value: syncedAt.formatted(date: .abbreviated, time: .shortened)
                    )
                }
            } footer: {
                Text(L("settings.cenew.localOnly"))
            }

            Section(L("settings.cenew.devices")) {
                if service.devices.isEmpty {
                    Text(L("settings.cenew.noDevices"))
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
                    }
                }

                Button(L("settings.cenew.scan")) {
                    service.startScanning()
                }
                Button(L("settings.cenew.stopScan")) {
                    service.stopScanning()
                }
            }

            if store.state.cenewBand != .empty {
                Section(L("settings.cenew.latest")) {
                    if let battery = store.state.cenewBand.batteryPercent {
                        LabeledContent(
                            L("settings.cenew.battery"),
                            value: "\(battery)%"
                        )
                    }
                    if let heartRate = store.state.cenewBand.latestHeartRate {
                        LabeledContent(
                            L("settings.cenew.heartRate"),
                            value: "\(Int(heartRate.beatsPerMinute.rounded())) bpm"
                        )
                    }
                    if let oxygen = store.state.cenewBand.latestBloodOxygen {
                        LabeledContent(
                            L("settings.cenew.oxygen"),
                            value: "\(oxygen.percent)%"
                        )
                    }
                    if let firmware = store.state.cenewBand.firmwareVersion {
                        LabeledContent(L("settings.cenew.firmware"), value: firmware)
                    }
                }
            }

            Section(L("settings.cenew.actions")) {
                Button(L("settings.cenew.sync")) { service.syncHistory() }
                Button(L("settings.cenew.measureHeart")) {
                    service.startHeartRateMeasurement()
                }
                Button(L("settings.cenew.measureOxygen")) {
                    service.startBloodOxygenMeasurement()
                }
                Button(L("settings.cenew.refreshBattery")) {
                    service.requestBattery()
                }
            }

            Section {
                Button(L("settings.cenew.forget"), role: .destructive) {
                    showsForgetConfirmation = true
                }
            } footer: {
                Text(L("settings.cenew.measurementNote"))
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
    }
}
