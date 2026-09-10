import SwiftUI

struct BandDeviceView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject var service: CenewBandService
    @State private var selectedID: UUID?

    var body: some View {
        List {
            Section {
                LabeledContent(L("band.connection"), value: service.status.label)
                if let id = service.rememberedID {
                    LabeledContent(L("band.device"), value: String(id.uuidString.suffix(8)))
                }
                if let date = service.lastSyncedAt ?? store.state.bandHealth?.syncedAt {
                    LabeledContent(L("band.lastSync")) { Text(date, style: .date); Text(date, style: .time) }
                }
                if let firmware = service.firmware {
                    LabeledContent(L("band.firmware"), value: firmware)
                }
                if store.state.bandHealth?.isComplete == false {
                    Text(L("band.status.partial")).foregroundStyle(.secondary)
                }
                Text(L("band.experimental")).font(.caption).foregroundStyle(.secondary)
            }
            Section(L("band.device")) {
                if service.rememberedID == nil {
                    Button(L("band.scan")) { selectedID = nil; service.scan() }
                        .disabled(service.status == .scanning)
                    ForEach(service.devices) { device in
                        Button { selectedID = device.id } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(device.name)
                                    Text("\(device.id.uuidString.suffix(8)) · \(device.rssi) dBm")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if selectedID == device.id { Image(systemName: "checkmark.circle.fill") }
                            }
                        }
                        .accessibilityAddTraits(selectedID == device.id ? .isSelected : [])
                    }
                    Button(L("band.connect")) {
                        if let selectedID { service.connect(selectedID) }
                    }.disabled(selectedID == nil)
                } else {
                    Button(L("band.refresh")) { service.refresh() }
                        .disabled(!service.isConnected || service.status == .syncing)
                    if service.isConnected || service.status == .connecting {
                        Button(L("band.disconnect")) { service.disconnect() }
                    } else {
                        Button(L("band.reconnect")) { service.reconnect() }
                    }
                    Button(L("band.forget"), role: .destructive) { service.forget(); selectedID = nil }
                }
            }.disabled(store.isMockAccount)
            Section(L("band.data")) {
                let snapshot = store.state.bandHealth
                LabeledContent(L("band.steps"), value: snapshot?.steps(on: Date()).map(String.init) ?? "—")
                LabeledContent(L("band.heart"), value: snapshot?.latestHeartRate.map { "\(Int($0.beatsPerMinute)) bpm" } ?? "—")
                LabeledContent(L("band.oxygen"), value: snapshot?.latestOxygen.map { "\($0)%" } ?? "—")
                if store.state.healthDetails.sleep.source == HealthSourceID.band {
                    LabeledContent(L("band.sleep"), value: "\(store.state.healthDetails.sleep.asleepMinutes) " + L("band.minutes"))
                } else {
                    LabeledContent(L("band.sleep"), value: "—")
                }
                Text(L("band.unitsPending")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle(L("band.title"))
        .onDisappear { service.stopScan() }
    }
}

struct BandIntegrationRow: View {
    @ObservedObject var service: CenewBandService
    var body: some View {
        NavigationLink {
            BandDeviceView(service: service)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "waveform.path.ecg").foregroundStyle(Color.pulseMintDark)
                VStack(alignment: .leading) {
                    Text(L("band.title")).font(.subheadline.weight(.semibold))
                    Text(service.status.label).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }.padding(14)
        }.buttonStyle(.plain)
    }
}
