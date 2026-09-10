// Adapted from saksham2001/PulseLoopiOS LuckRing BLE transport.
// Upstream b35646d0c02329a43b447c8ef708fa9e84fc7695, CC BY 4.0.
// Changes: Aster-only service discovery, explicit selection, restoration and local snapshot sink.
// See THIRD_PARTY_NOTICES.md for attribution and license.
@preconcurrency import CoreBluetooth
import Foundation
import os

@MainActor
final class CenewBandService: NSObject, ObservableObject {
    struct Device: Identifiable {
        let id: UUID
        let name: String
        let rssi: Int
    }
    enum Status: String {
        case idle, scanning, connecting, connected, syncing, synced, partial, failed, unavailable, saveFailed
        var label: String { L("band.status." + rawValue) }
    }
    @Published private(set) var status: Status = .idle
    @Published private(set) var devices: [Device] = []
    @Published private(set) var rememberedID: UUID?
    @Published private(set) var firmware: String?
    @Published private(set) var lastSyncedAt: Date?
    var onSnapshot: ((BandHealthSnapshot) throws -> Void)?
    var isConnected: Bool { peripheral?.state == .connected && writeCharacteristic != nil && notifyCharacteristic?.isNotifying == true }

    private static let associationKey = "aster.luckring.peripheral"
    private let log = Logger(subsystem: "org.example.aster", category: "luckring")
    private var central: CBCentralManager?
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var peripheral: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?
    private var notifyCharacteristic: CBCharacteristic?
    private var wantsConnection = false
    private var wantsScan = false
    private var decoder = CenewFrameDecoder()
    private var machine = CenewBandStateMachine()
    private var records: [CenewHealthRecord] = []
    private var writes: [Data] = []
    private var waitingForWrite = false
    private var timeoutTask: Task<Void, Never>?
    private var settleTask: Task<Void, Never>?
    private var connectionTask: Task<Void, Never>?
    private var scanTask: Task<Void, Never>?

    override init() {
        rememberedID = UserDefaults.standard.string(forKey: Self.associationKey).flatMap(UUID.init(uuidString:))
        super.init()
    }

    func restoreIfRemembered() {
        guard rememberedID != nil else { return }
        wantsConnection = true
        activate()
    }
    private func activate() {
        guard central == nil else { return }
        central = CBCentralManager(delegate: self, queue: .main,
            options: [CBCentralManagerOptionRestoreIdentifierKey: "aster.luckring.central"])
    }
    func scan() {
        guard !wantsConnection && !isConnected else { return }
        wantsScan = true
        devices = []; peripherals = [:]
        activate()
        beginScan()
    }
    private func beginScan() {
        guard wantsScan, central?.state == .poweredOn else { return }
        status = .scanning
        central?.scanForPeripherals(withServices: [CBUUID(string: CenewUUIDs.service)])
        scanTask?.cancel()
        scanTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(12))
            guard !Task.isCancelled else { return }
            self?.stopScan()
        }
    }
    func stopScan() {
        wantsScan = false; central?.stopScan(); scanTask?.cancel()
        if status == .scanning { status = .idle }
    }
    func connect(_ id: UUID) {
        guard let target = peripherals[id], !wantsConnection else { return }
        stopScan()
        rememberedID = id
        UserDefaults.standard.set(id.uuidString, forKey: Self.associationKey)
        wantsConnection = true
        beginConnection(target)
    }
    func reconnect() {
        guard rememberedID != nil, !wantsConnection else { return }
        wantsConnection = true
        activate()
        reconnectRemembered()
    }
    private func reconnectRemembered() {
        guard central?.state == .poweredOn, wantsConnection, peripheral == nil,
              let id = rememberedID else { return }
        guard let target = central?.retrievePeripherals(withIdentifiers: [id]).first else {
            wantsConnection = false; status = .failed; return
        }
        beginConnection(target)
    }
    private func beginConnection(_ target: CBPeripheral) {
        peripheral = target; target.delegate = self
        status = .connecting
        armConnectionTimeout()
        if target.state == .connected {
            target.discoverServices([CBUUID(string: CenewUUIDs.service)])
        } else { central?.connect(target) }
    }
    private func armConnectionTimeout() {
        connectionTask?.cancel()
        connectionTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled else { return }
            self?.failConnection()
        }
    }
    func disconnect() {
        wantsConnection = false; stopScan()
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        clearConnection(); status = .idle
    }
    func forget() {
        disconnect(); rememberedID = nil; lastSyncedAt = nil; firmware = nil
        UserDefaults.standard.removeObject(forKey: Self.associationKey)
    }
    func refresh() {
        guard isConnected, machine.currentDataType == nil else { return }
        records = []; decoder.reset(); status = .syncing
        process(machine.handle(.connected))
    }
    private func clearConnection() {
        connectionTask?.cancel(); timeoutTask?.cancel(); settleTask?.cancel()
        _ = machine.handle(.disconnected)
        decoder.reset(); records = []; writes = []; waitingForWrite = false
        peripheral = nil; writeCharacteristic = nil; notifyCharacteristic = nil
    }
    private func failConnection() {
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        if !records.isEmpty { saveSnapshot(complete: false) } else { status = .failed }
        wantsConnection = false; clearConnection()
        log.error("BLE connection failed")
    }
    private func process(_ actions: [CenewBandAction]) {
        for action in actions {
            switch action {
            case let .write(data): writes.append(data); drainWrites()
            case let .records(values): records.append(contentsOf: values)
            case let .deviceInfo(value): firmware = value
            case .cancelTimers: timeoutTask?.cancel(); settleTask?.cancel()
            case let .armTimeout(seconds):
                timeoutTask?.cancel()
                timeoutTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(seconds))
                    guard !Task.isCancelled, let self else { return }
                    self.process(self.machine.handle(.timedOut))
                }
            case let .armSettle(seconds):
                settleTask?.cancel()
                settleTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(seconds))
                    guard !Task.isCancelled, let self else { return }
                    self.process(self.machine.handle(.settled))
                }
            case .completed:
                saveSnapshot(complete: true)
            case .failed:
                saveSnapshot(complete: false)
                log.error("BLE sync incomplete")
            }
        }
    }
    private func saveSnapshot(complete: Bool) {
        defer { records = [] }
        guard complete || !records.isEmpty else { status = .failed; return }
        guard let id = peripheral?.identifier, let onSnapshot else { status = .saveFailed; return }
        let snapshot = BandHealthSnapshot(deviceID: id, syncedAt: Date(), records: records, isComplete: complete)
        do {
            try onSnapshot(snapshot)
            if complete { lastSyncedAt = snapshot.syncedAt }
            status = complete ? .synced : .partial
        } catch { status = .saveFailed; log.error("Local snapshot save failed") }
    }

    private func drainWrites() {
        guard let peripheral, let characteristic = writeCharacteristic, !waitingForWrite else { return }
        let type: CBCharacteristicWriteType = characteristic.properties.contains(.write) ? .withResponse : .withoutResponse
        while !writes.isEmpty {
            if type == .withoutResponse && !peripheral.canSendWriteWithoutResponse { return }
            let data = writes.removeFirst()
            peripheral.writeValue(data, for: characteristic, type: type)
            if type == .withResponse { waitingForWrite = true; return }
        }
    }
}

extension CenewBandService: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central.state == .poweredOn else {
            clearConnection(); status = .unavailable; return
        }
        if wantsScan { beginScan() }
        else if wantsConnection { reconnectRemembered() }
    }
    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        guard wantsConnection, let id = rememberedID,
              let target = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral])?.first(where: { $0.identifier == id }) else { return }
        // Discovery is restarted when powered on; restored characteristic references are not trusted.
        peripherals[id] = target
    }
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard wantsScan else { return }
        peripherals[peripheral.identifier] = peripheral
        devices.removeAll { $0.id == peripheral.identifier }
        devices.append(Device(id: peripheral.identifier,
            name: advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? L("band.unnamed"), rssi: RSSI.intValue))
        devices.sort { $0.rssi > $1.rssi }
    }
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard wantsConnection, self.peripheral === peripheral else { central.cancelPeripheralConnection(peripheral); return }
        peripheral.discoverServices([CBUUID(string: CenewUUIDs.service)])
    }
    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard self.peripheral === peripheral else { return }
        failConnection()
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard self.peripheral === peripheral else { return }
        if !records.isEmpty { saveSnapshot(complete: false) }
        clearConnection()
        // Reconnect only the explicitly selected association; manual disconnect cleared intent.
        if wantsConnection { reconnectRemembered() } else { status = .idle }
    }
}

extension CenewBandService: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard self.peripheral === peripheral, wantsConnection else { return }
        guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == CBUUID(string: CenewUUIDs.service) }) else { failConnection(); return }
        peripheral.discoverCharacteristics([CBUUID(string: CenewUUIDs.notify), CBUUID(string: CenewUUIDs.write)], for: service)
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard self.peripheral === peripheral, wantsConnection else { return }
        guard error == nil,
              let notify = service.characteristics?.first(where: { $0.uuid == CBUUID(string: CenewUUIDs.notify) && $0.properties.contains(.notify) }),
              let write = service.characteristics?.first(where: { $0.uuid == CBUUID(string: CenewUUIDs.write) && ($0.properties.contains(.write) || $0.properties.contains(.writeWithoutResponse)) }) else { failConnection(); return }
        notifyCharacteristic = notify; writeCharacteristic = write
        peripheral.setNotifyValue(true, for: notify)
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral, characteristic === notifyCharacteristic else { return }
        guard error == nil, characteristic.isNotifying else { failConnection(); return }
        connectionTask?.cancel(); status = .connected; refresh()
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral, characteristic === notifyCharacteristic else { return }
        guard error == nil, let data = characteristic.value else { failConnection(); return }
        do {
            if let frame = try decoder.consume(data) { process(machine.handle(.frame(frame))) }
        } catch { log.error("Malformed BLE frame, length \(data.count)"); failConnection() }
    }
    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral, characteristic === writeCharacteristic else { return }
        guard error == nil else { failConnection(); return }
        waitingForWrite = false; drainWrites()
    }
    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        guard self.peripheral === peripheral else { return }
        drainWrites()
    }
}
