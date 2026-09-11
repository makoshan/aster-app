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
    @Published private(set) var measurementState: CenewBandMeasurementState = .idle
    @Published private(set) var historyProgress: CenewBandHistoryProgress?
    @Published private(set) var hasRememberedDevice = false

    var interactionState: CenewBandInteractionState {
        CenewBandInteractionState(
            phase: connectionState.phase,
            measurement: measurementState,
            historyProgress: historyProgress,
            hasRememberedDevice: hasRememberedDevice
        )
    }

    var connectedDeviceName: String? {
        switch connectionState {
        case let .connected(name), let .syncing(name): name
        default: nil
        }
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
    private var periodicRefreshTask: Task<Void, Never>?
    private var lastHistoryCompletedAt: Date?
    private var measurementTask: Task<Void, Never>?
    private var heartRateWindow = CenewHeartRateWindow()
    private var diagnosticLog = CenewDiagnosticLog()
    private var notificationsSubscribed = false
    private var historyStartedAt: Date?
    private var measurementStartedAt: Date?
    private var wantsScanning = false
    private var pendingReconnectID: UUID?

    private static let lastDeviceKey = "cenew.f618.lastPeripheralID"

    override init() {
        super.init()
        hasRememberedDevice = rememberedDeviceID != nil
    }

    func startScanning() {
        diagnosticLog.record(.scanStarted, category: .connection)
        wantsScanning = true
        devices = []
        discoveredPeripherals = [:]
        ensureCentralManager()
        beginScanningIfPossible()
    }

    func stopScanning() {
        wantsScanning = false
        pendingReconnectID = nil
        centralManager?.stopScan()
        if connectedPeripheral == nil {
            connectionState = .idle
        }
    }

    func connect(to deviceID: UUID) {
        guard let centralManager,
              let peripheral = discoveredPeripherals[deviceID]
        else { return }
        pendingReconnectID = nil
        connect(peripheral, using: centralManager)
    }

    func reconnectLastDevice() {
        guard let identifier = rememberedDeviceID else { return }
        pendingReconnectID = identifier
        startScanning()
        pendingReconnectID = identifier
    }

    private func connect(_ peripheral: CBPeripheral, using centralManager: CBCentralManager) {
        diagnosticLog.record(.connecting, category: .connection)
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
        guard connectedPeripheral != nil, interactionState.canSync else { return }
        historyStartedAt = Date()
        diagnosticLog.record(.historyStarted, category: .history)
        historySync = CenewBandHistorySync(initialSequence: 64)
        handle(historySync.start())
        scheduleHistoryPolling()
    }

    /// Refreshes only while this service is alive, connected, and otherwise
    /// idle. iOS may suspend the app, so callers also invoke this on view entry.
    func refreshHistoryIfDue(now: Date = Date()) {
        guard CenewHistoryRefreshPolicy.shouldRefresh(
            interaction: interactionState,
            lastCompletedAt: lastHistoryCompletedAt,
            now: now
        ) else { return }
        syncHistory()
    }

    func prepareDiagnosticsExport(firmwareVersion: String?) -> URL? {
        let generatedAt = Date()
        diagnosticLog.record(.exportPrepared, category: .export, at: generatedAt)
        let progress = historyProgress
        let report = diagnosticLog.report(
            generatedAt: generatedAt,
            appVersion: Self.appVersion,
            systemVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            firmwareVersion: firmwareVersion,
            connectionPhase: interactionState.phase.diagnosticPhase,
            notificationsSubscribed: notificationsSubscribed,
            syncItemNumber: progress?.currentItemNumber,
            syncItemCount: progress?.totalCount
        )

        do {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("aster-luckring-diagnostics.json")
            try report.jsonData().write(to: url, options: .atomic)
            return url
        } catch {
            diagnosticLog.record(
                .operationFailed,
                category: .error,
                errorCategory: .exportFailed
            )
            return nil
        }
    }

    func requestBattery() {
        guard interactionState.canRefreshBattery else { return }
        send(commandEncoder.request(CenewDataType.battery))
    }

    func startHeartRateMeasurement() {
        startMeasurement(.heartRate)
    }

    func stopHeartRateMeasurement() {
        stopMeasurement(.heartRate)
    }

    func startBloodOxygenMeasurement() {
        startMeasurement(.bloodOxygen)
    }

    func stopBloodOxygenMeasurement() {
        stopMeasurement(.bloodOxygen)
    }

    func stopMeasurement() {
        guard case let .measuring(kind) = measurementState else { return }
        stopMeasurement(kind)
    }

    func forget() {
        let identifier = connectedPeripheral?.identifier ?? rememberedDeviceID
        if connectedPeripheral != nil {
            send(commandEncoder.unbind())
            drainWrites()
        }
        if let identifier {
            UserDefaults.standard.removeObject(forKey: pairKey(identifier))
        }
        UserDefaults.standard.removeObject(forKey: Self.lastDeviceKey)
        hasRememberedDevice = false
        pendingReconnectID = nil
        disconnect()
        onForget?()
    }

    func disconnect() {
        wantsScanning = false
        stopActiveMeasurementIfNeeded()
        resetTransientOperations()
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

    private func startMeasurement(_ kind: CenewMeasurementKind) {
        guard interactionState.canMeasure else { return }
        measurementTask?.cancel()
        let startedAt = Date()
        measurementStartedAt = startedAt
        diagnosticLog.record(
            .measurementStarted,
            category: .measurement,
            at: startedAt
        )
        if kind == .heartRate {
            heartRateWindow.begin(at: startedAt)
        }
        measurementState = .measuring(kind)
        send(measurementCommand(kind, on: true))
        measurementTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled,
                      self.measurementState == .measuring(kind)
                else { return }

                let now = Date()
                if kind == .heartRate, self.heartRateWindow.contactLost(at: now) {
                    self.timeOutMeasurement(kind)
                    return
                }
                if now.timeIntervalSince(startedAt) >= 60 {
                    self.timeOutMeasurement(kind)
                    return
                }
            }
        }
    }

    private func stopMeasurement(_ kind: CenewMeasurementKind) {
        guard measurementState == .measuring(kind) else { return }
        measurementTask?.cancel()
        measurementTask = nil
        send(measurementCommand(kind, on: false))
        measurementState = .idle
        diagnosticLog.record(
            .measurementFinished,
            category: .measurement,
            durationMilliseconds: elapsedMilliseconds(since: measurementStartedAt)
        )
        measurementStartedAt = nil
        if kind == .heartRate {
            heartRateWindow = CenewHeartRateWindow()
        }
    }

    private func timeOutMeasurement(_ kind: CenewMeasurementKind) {
        guard measurementState == .measuring(kind) else { return }
        send(measurementCommand(kind, on: false))
        measurementState = .timedOut(kind)
        measurementTask = nil
        diagnosticLog.record(
            .measurementTimedOut,
            category: .measurement,
            durationMilliseconds: elapsedMilliseconds(since: measurementStartedAt)
        )
        measurementStartedAt = nil
        if kind == .heartRate {
            heartRateWindow = CenewHeartRateWindow()
        }
    }

    private func measurementCommand(
        _ kind: CenewMeasurementKind,
        on: Bool
    ) -> CenewEnvelope {
        switch kind {
        case .heartRate: commandEncoder.liveHeartRate(on: on)
        case .bloodOxygen: commandEncoder.liveBloodOxygen(on: on)
        }
    }

    private func stopActiveMeasurementIfNeeded() {
        guard case let .measuring(kind) = measurementState else { return }
        send(measurementCommand(kind, on: false))
    }

    private func resetTransientOperations() {
        historyTask?.cancel()
        historyTask = nil
        periodicRefreshTask?.cancel()
        periodicRefreshTask = nil
        historySync.cancel()
        historyProgress = nil
        historyStartedAt = nil
        measurementTask?.cancel()
        measurementTask = nil
        measurementState = .idle
        heartRateWindow = CenewHeartRateWindow()
        measurementStartedAt = nil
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
        startPeriodicRefreshLoop()
    }

    private func send(_ envelope: CenewEnvelope) {
        guard connectedPeripheral != nil else { return }
        do {
            writeQueue.append(contentsOf: try packetizer.packets(for: envelope))
            drainWrites()
        } catch {
            diagnosticLog.record(
                .operationFailed,
                category: .error,
                errorCategory: .invalidCommand
            )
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
            historyProgress = CenewBandHistoryProgress(
                completedCount: historySync.completedItemCount,
                totalCount: historySync.totalItemCount,
                currentDataType: historySync.currentType
            )
            connectionState = .syncing(
                displayName(for: connectedPeripheral, advertised: nil)
            )
            send(frame)
        case .completed:
            let completedAt = Date()
            lastHistoryCompletedAt = completedAt
            diagnosticLog.record(
                .historyCompleted,
                category: .history,
                at: completedAt,
                durationMilliseconds: elapsedMilliseconds(
                    since: historyStartedAt,
                    now: completedAt
                )
            )
            historyStartedAt = nil
            historyProgress = nil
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

    private func startPeriodicRefreshLoop() {
        periodicRefreshTask?.cancel()
        periodicRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(
                    for: .seconds(CenewHistoryRefreshPolicy.interval)
                )
                guard let self, !Task.isCancelled else { return }
                self.refreshHistoryIfDue()
            }
        }
    }

    private func pairKey(_ identifier: UUID) -> String {
        "cenew.f618.paired.\(identifier.uuidString)"
    }

    private var rememberedDeviceID: UUID? {
        guard let value = UserDefaults.standard.string(forKey: Self.lastDeviceKey)
        else { return nil }
        return UUID(uuidString: value)
    }

    private func clearConnection() {
        notificationsSubscribed = false
        notifyCharacteristic = nil
        writeCharacteristic = nil
        connectedPeripheral = nil
        frameDecoder.reset()
    }

    private func elapsedMilliseconds(
        since start: Date?,
        now: Date = Date()
    ) -> Int? {
        guard let start, now >= start else { return nil }
        return Int((now.timeIntervalSince(start) * 1_000).rounded())
    }

    private static var appVersion: String {
        let short = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? "unknown"
        let build = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleVersion"
        ) as? String
        guard let build, !build.isEmpty else { return short }
        return "\(short) (\(build))"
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
        if pendingReconnectID == device.id {
            pendingReconnectID = nil
            connect(peripheral, using: central)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        diagnosticLog.record(.connected, category: .connection)
        connectedPeripheral = peripheral
        peripheral.delegate = self
        peripheral.discoverServices([serviceUUID])
    }

    func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: (any Error)?
    ) {
        diagnosticLog.record(
            .operationFailed,
            category: .error,
            errorCategory: .connectionFailed
        )
        resetTransientOperations()
        clearConnection()
        connectionState = .failed(L("svc.cenew.connectFailed"))
    }

    func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: (any Error)?
    ) {
        diagnosticLog.record(.disconnected, category: .connection)
        resetTransientOperations()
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
            diagnosticLog.record(
                .operationFailed,
                category: .error,
                errorCategory: .serviceUnavailable
            )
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
            diagnosticLog.record(
                .operationFailed,
                category: .error,
                errorCategory: .channelUnavailable
            )
            connectionState = .failed(L("svc.cenew.noChannels"))
            return
        }
        notifyCharacteristic = service.characteristics?.first { $0.uuid == notifyUUID }
        writeCharacteristic = service.characteristics?.first { $0.uuid == writeUUID }
        guard let notifyCharacteristic, writeCharacteristic != nil else {
            diagnosticLog.record(
                .operationFailed,
                category: .error,
                errorCategory: .channelUnavailable
            )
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
            diagnosticLog.record(
                .operationFailed,
                category: .error,
                errorCategory: .subscriptionFailed
            )
            connectionState = .failed(L("svc.ble.subscribeFailed"))
            return
        }
        notificationsSubscribed = true
        diagnosticLog.record(
            .notificationSubscribed,
            category: .subscription
        )
        UserDefaults.standard.set(
            peripheral.identifier.uuidString,
            forKey: Self.lastDeviceKey
        )
        hasRememberedDevice = true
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
            diagnosticLog.record(.decodedEnvelope, category: .protocolFlow)
            if envelope.command == .send {
                enqueue(
                    packetizer.ack(
                        dataType: envelope.dataType,
                        sequence: envelope.sequence,
                        deviceType: envelope.deviceType
                    )
                )
            }
            if envelope.command != .ack {
                historySync.noteReceived(dataType: envelope.dataType)
            }
            let receivedAt = Date()
            var events = recordDecoder.decode(envelope, now: receivedAt)
            if envelope.dataType == CenewDataType.liveHeartRate,
               measurementState == .measuring(.heartRate) {
                events = processSpotHeartRate(events, receivedAt: receivedAt)
            }
            for event in events {
                guard case let .measurementFinished(kind, _) = event,
                      measurementState == .measuring(kind)
                else { continue }
                measurementTask?.cancel()
                measurementTask = nil
                measurementState = .idle
                diagnosticLog.record(
                    .measurementFinished,
                    category: .measurement,
                    durationMilliseconds: elapsedMilliseconds(
                        since: measurementStartedAt,
                        now: receivedAt
                    )
                )
                measurementStartedAt = nil
            }
            if !events.isEmpty {
                onEvents?(events, receivedAt)
            }
            if envelope.dataType == CenewDataType.pairFinished,
               let identifier = connectedPeripheral?.identifier {
                UserDefaults.standard.set(true, forKey: pairKey(identifier))
            }
        } catch {
            frameDecoder.reset()
            diagnosticLog.record(
                .operationFailed,
                category: .error,
                errorCategory: .invalidFrame
            )
            connectionState = .failed(L("svc.cenew.invalidPacket"))
        }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        drainWrites()
    }

    private func processSpotHeartRate(
        _ events: [CenewBandEvent],
        receivedAt: Date
    ) -> [CenewBandEvent] {
        var passthrough: [CenewBandEvent] = []
        var deviceFinished = false

        for event in events {
            switch event {
            case let .heartRate(beatsPerMinute, _):
                heartRateWindow.collect(beatsPerMinute, at: receivedAt)
            case .measurementFinished(.heartRate, _):
                deviceFinished = true
            default:
                passthrough.append(event)
            }
        }

        if let stableValue = heartRateWindow.stableValue {
            measurementTask?.cancel()
            measurementTask = nil
            send(measurementCommand(.heartRate, on: false))
            measurementState = .idle
            diagnosticLog.record(
                .measurementFinished,
                category: .measurement,
                at: receivedAt,
                durationMilliseconds: elapsedMilliseconds(
                    since: measurementStartedAt,
                    now: receivedAt
                )
            )
            measurementStartedAt = nil
            heartRateWindow = CenewHeartRateWindow()
            passthrough.append(
                .heartRate(
                    beatsPerMinute: stableValue,
                    observedAt: receivedAt
                )
            )
        } else if deviceFinished {
            timeOutMeasurement(.heartRate)
        }

        return passthrough
    }
}

private extension CenewBandService {
    func displayName(for peripheral: CBPeripheral?, advertised: String?) -> String {
        guard let peripheral else { return L("svc.cenew.defaultName") }
        return displayName(for: peripheral, advertised: advertised)
    }
}

private extension CenewBandService.ConnectionState {
    var phase: CenewBandSessionPhase {
        switch self {
        case .idle: .idle
        case .bluetoothUnavailable: .bluetoothUnavailable
        case .scanning: .scanning
        case .connecting: .connecting
        case .connected: .connected
        case .syncing: .syncing
        case .failed: .failed
        }
    }
}

private extension CenewBandSessionPhase {
    var diagnosticPhase: CenewDiagnosticConnectionPhase {
        switch self {
        case .idle: .idle
        case .bluetoothUnavailable: .bluetoothUnavailable
        case .scanning: .scanning
        case .connecting: .connecting
        case .connected: .connected
        case .syncing: .syncing
        case .failed: .failed
        }
    }
}
