@preconcurrency import CoreBluetooth
import Foundation

/// CoreBluetooth transport for Cenew F618 / LuckRing devices. All decoding and
/// command construction stays in AsterCore source files; this class only owns
/// discovery, connection, serialized writes, and lifecycle callbacks.
@MainActor
final class CenewBandService: NSObject, ObservableObject {
    struct Device: Identifiable, Equatable {
        let id: UUID
        let name: String
        let rssi: Int
    }

    enum ConnectionState: Equatable {
        case idle
        case bluetoothUnavailable
        case scanning
        case connecting(String)
        case connected(String)
        case syncing(String)
        case failed(String)

        var label: String {
            switch self {
            case .idle: L("svc.cenew.idle")
            case .bluetoothUnavailable: L("svc.ble.bluetoothUnavailable")
            case .scanning: L("svc.cenew.scanning")
            case let .connecting(name): L("svc.cenew.connecting", name)
            case let .connected(name): L("svc.cenew.connected", name)
            case let .syncing(name): L("svc.cenew.syncing", name)
            case let .failed(reason): reason
            }
        }
    }

    @Published private(set) var devices: [Device] = []
    @Published private(set) var connectionState: ConnectionState = .idle {
        didSet { onStatusChange?(connectionState) }
    }

    var onEvents: (([CenewBandEvent], Date) -> Void)?
    var onStatusChange: ((ConnectionState) -> Void)?
    var onForget: (() -> Void)?
    var profileProvider: (() -> CenewBandProfile)?

    private let serviceUUID = CBUUID(string: CenewBandUUIDs.service)
    private let notifyUUID = CBUUID(string: CenewBandUUIDs.notify)
    private let writeUUID = CBUUID(string: CenewBandUUIDs.write)
    private let packetizer = CenewFramePacketizer()
    private let recordDecoder = CenewBandRecordDecoder()

    private var centralManager: CBCentralManager?
    private var discoveredPeripherals: [UUID: CBPeripheral] = [:]
    private var connectedPeripheral: CBPeripheral?
    private var notifyCharacteristic: CBCharacteristic?
    private var writeCharacteristic: CBCharacteristic?
    private var writeQueue: [Data] = []
    private var frameDecoder = CenewFrameDecoder()
    private var commandEncoder = CenewBandCommandEncoder()
    private var historySync = CenewBandHistorySync(initialSequence: 64)
    private var historyTask: Task<Void, Never>?
    private var wantsScanning = false

    override init() {
        super.init()
    }

    func startScanning() {
        wantsScanning = true
        devices = []
        discoveredPeripherals = [:]
        ensureCentralManager()
        beginScanningIfPossible()
    }

    func stopScanning() {
        wantsScanning = false
        centralManager?.stopScan()
        if connectedPeripheral == nil {
            connectionState = .idle
        }
    }

    func connect(to deviceID: UUID) {
        guard let centralManager,
              let peripheral = discoveredPeripherals[deviceID]
        else { return }
        wantsScanning = false
        centralManager.stopScan()
        connectedPeripheral = peripheral
        peripheral.delegate = self
        connectionState = .connecting(displayName(for: peripheral, advertised: nil))
        centralManager.connect(
            peripheral,
            options: [CBConnectPeripheralOptionNotifyOnDisconnectionKey: true]
        )
    }

    func syncHistory() {
        guard connectedPeripheral != nil else { return }
        historySync = CenewBandHistorySync(initialSequence: 64)
        handle(historySync.start())
        scheduleHistoryPolling()
    }

    func requestBattery() {
        send(commandEncoder.request(CenewDataType.battery))
    }

    func startHeartRateMeasurement() {
        send(commandEncoder.liveHeartRate(on: true))
    }

    func stopHeartRateMeasurement() {
        send(commandEncoder.liveHeartRate(on: false))
    }

    func startBloodOxygenMeasurement() {
        send(commandEncoder.liveBloodOxygen(on: true))
    }

    func stopBloodOxygenMeasurement() {
        send(commandEncoder.liveBloodOxygen(on: false))
    }

    func forget() {
        if connectedPeripheral != nil {
            send(commandEncoder.unbind())
            drainWrites()
        }
        if let identifier = connectedPeripheral?.identifier {
            UserDefaults.standard.removeObject(forKey: pairKey(identifier))
        }
        disconnect()
        onForget?()
    }

    func disconnect() {
        wantsScanning = false
        historyTask?.cancel()
        historyTask = nil
        historySync.cancel()
        writeQueue.removeAll()
        centralManager?.stopScan()
        if let connectedPeripheral {
            centralManager?.cancelPeripheralConnection(connectedPeripheral)
        }
        clearConnection()
        connectionState = .idle
    }

    private func ensureCentralManager() {
        guard centralManager == nil else { return }
        centralManager = CBCentralManager(delegate: self, queue: .main)
    }

    private func beginScanningIfPossible() {
        guard let centralManager else { return }
        switch centralManager.state {
        case .poweredOn:
            connectionState = .scanning
            centralManager.scanForPeripherals(
                withServices: [serviceUUID],
                options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
            )
        case .unknown, .resetting:
            connectionState = .idle
        case .poweredOff, .unauthorized, .unsupported:
            connectionState = .bluetoothUnavailable
        @unknown default:
            connectionState = .bluetoothUnavailable
        }
    }

    private func displayName(
        for peripheral: CBPeripheral,
        advertised: String?
    ) -> String {
        advertised ?? peripheral.name ?? L("svc.cenew.defaultName")
    }

    private func startProtocol() {
        guard let peripheral = connectedPeripheral else { return }
        let firstPair = !UserDefaults.standard.bool(
            forKey: pairKey(peripheral.identifier)
        )
        send(
            commandEncoder.startupBundle(
                profile: profileProvider?() ?? .anonymous,
                stepGoal: 10_000,
                firstPair: firstPair
            )
        )
        send(
            commandEncoder.automaticMonitoring(
                heartRate: true,
                intervalMinutes: 30,
                bloodOxygen: true
            )
        )
        send(commandEncoder.request(CenewDataType.deviceInfo))
        send(commandEncoder.request(CenewDataType.battery))
        send(commandEncoder.request(CenewDataType.deviceSync))
        syncHistory()
    }

    private func send(_ envelope: CenewEnvelope) {
        guard connectedPeripheral != nil else { return }
        do {
            writeQueue.append(contentsOf: try packetizer.packets(for: envelope))
            drainWrites()
        } catch {
            connectionState = .failed(L("svc.cenew.invalidCommand"))
        }
    }

    private func enqueue(_ packet: Data) {
        writeQueue.append(packet)
        drainWrites()
    }

    private func drainWrites() {
        guard let peripheral = connectedPeripheral,
              let writeCharacteristic
        else { return }
        while !writeQueue.isEmpty, peripheral.canSendWriteWithoutResponse {
            peripheral.writeValue(
                writeQueue.removeFirst(),
                for: writeCharacteristic,
                type: .withoutResponse
            )
        }
    }

    private func handle(_ step: CenewHistorySyncStep) {
        switch step {
        case .none:
            break
        case let .request(frame):
            connectionState = .syncing(
                displayName(for: connectedPeripheral, advertised: nil)
            )
            send(frame)
        case .completed:
            connectionState = .connected(
                displayName(for: connectedPeripheral, advertised: nil)
            )
        }
    }

    private func scheduleHistoryPolling() {
        historyTask?.cancel()
        guard historySync.isRunning else { return }
        historyTask = Task { [weak self] in
            while let self, !Task.isCancelled, self.historySync.isRunning {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                self.handle(self.historySync.poll())
            }
        }
    }

    private func pairKey(_ identifier: UUID) -> String {
        "cenew.f618.paired.\(identifier.uuidString)"
    }

    private func clearConnection() {
        notifyCharacteristic = nil
        writeCharacteristic = nil
        connectedPeripheral = nil
        frameDecoder.reset()
    }
}

extension CenewBandService: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if wantsScanning {
            beginScanningIfPossible()
        } else if central.state != .poweredOn {
            connectionState = .bluetoothUnavailable
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let advertised = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let device = Device(
            id: peripheral.identifier,
            name: displayName(for: peripheral, advertised: advertised),
            rssi: RSSI.intValue
        )
        discoveredPeripherals[device.id] = peripheral
        if let index = devices.firstIndex(where: { $0.id == device.id }) {
            devices[index] = device
        } else {
            devices.append(device)
        }
        devices.sort { $0.rssi > $1.rssi }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        connectedPeripheral = peripheral
        peripheral.delegate = self
        peripheral.discoverServices([serviceUUID])
    }

    func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: (any Error)?
    ) {
        clearConnection()
        connectionState = .failed(L("svc.cenew.connectFailed"))
    }

    func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: (any Error)?
    ) {
        clearConnection()
        connectionState = .idle
    }
}

extension CenewBandService: @preconcurrency CBPeripheralDelegate {
    func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverServices error: (any Error)?
    ) {
        guard error == nil,
              let service = peripheral.services?.first(where: { $0.uuid == serviceUUID })
        else {
            connectionState = .failed(L("svc.cenew.noService"))
            return
        }
        peripheral.discoverCharacteristics([notifyUUID, writeUUID], for: service)
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: (any Error)?
    ) {
        guard error == nil else {
            connectionState = .failed(L("svc.cenew.noChannels"))
            return
        }
        notifyCharacteristic = service.characteristics?.first { $0.uuid == notifyUUID }
        writeCharacteristic = service.characteristics?.first { $0.uuid == writeUUID }
        guard let notifyCharacteristic, writeCharacteristic != nil else {
            connectionState = .failed(L("svc.cenew.noChannels"))
            return
        }
        peripheral.setNotifyValue(true, for: notifyCharacteristic)
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: (any Error)?
    ) {
        guard error == nil, characteristic.isNotifying else {
            connectionState = .failed(L("svc.ble.subscribeFailed"))
            return
        }
        connectionState = .connected(displayName(for: peripheral, advertised: nil))
        startProtocol()
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: (any Error)?
    ) {
        guard error == nil,
              characteristic.uuid == notifyUUID,
              let value = characteristic.value
        else { return }
        do {
            guard let envelope = try frameDecoder.consume(value) else { return }
            if envelope.command == .send {
                enqueue(
                    packetizer.ack(
                        dataType: envelope.dataType,
                        sequence: envelope.sequence,
                        deviceType: envelope.deviceType
                    )
                )
            }
            historySync.noteReceived(dataType: envelope.dataType)
            let events = recordDecoder.decode(envelope)
            if !events.isEmpty {
                onEvents?(events, Date())
            }
            if envelope.dataType == CenewDataType.pairFinished,
               let identifier = connectedPeripheral?.identifier {
                UserDefaults.standard.set(true, forKey: pairKey(identifier))
            }
        } catch {
            frameDecoder.reset()
            connectionState = .failed(L("svc.cenew.invalidPacket"))
        }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        drainWrites()
    }
}

private extension CenewBandService {
    func displayName(for peripheral: CBPeripheral?, advertised: String?) -> String {
        guard let peripheral else { return L("svc.cenew.defaultName") }
        return displayName(for: peripheral, advertised: advertised)
    }
}

