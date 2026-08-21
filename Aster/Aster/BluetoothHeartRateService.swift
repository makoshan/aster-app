@preconcurrency import CoreBluetooth
import Foundation

@MainActor
final class BluetoothHeartRateService: NSObject, ObservableObject {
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
        case failed(String)

        var label: String {
            switch self {
            case .idle:
                L("svc.ble.idle")
            case .bluetoothUnavailable:
                L("svc.ble.bluetoothUnavailable")
            case .scanning:
                L("svc.ble.scanning")
            case let .connecting(name):
                L("svc.ble.connecting", name)
            case let .connected(name):
                L("svc.ble.connected", name)
            case let .failed(reason):
                reason
            }
        }
    }

    @Published private(set) var devices: [Device] = []
    @Published private(set) var connectionState: ConnectionState = .idle {
        didSet { onStatusChange?(connectionState.label) }
    }

    var onMeasurement: ((BluetoothHeartRateMeasurement, Date, String) -> Void)?
    var onStatusChange: ((String) -> Void)?

    private static let heartRateService = CBUUID(string: "180D")
    private static let heartRateMeasurement = CBUUID(string: "2A37")

    private var centralManager: CBCentralManager!
    private var discoveredPeripherals: [UUID: CBPeripheral] = [:]
    private var connectedPeripheral: CBPeripheral?
    private var wantsScanning = false
    private var didAutoConnectFitbit = false

    override init() {
        super.init()
        centralManager = CBCentralManager(delegate: self, queue: .main)
    }

    func startScanning() {
        wantsScanning = true
        devices = []
        discoveredPeripherals = [:]
        didAutoConnectFitbit = false
        beginScanningIfPossible()
    }

    func rescan() {
        if let connectedPeripheral {
            centralManager.cancelPeripheralConnection(connectedPeripheral)
        }
        connectedPeripheral = nil
        centralManager.stopScan()
        startScanning()
    }

    func connect(to deviceID: UUID) {
        guard let peripheral = discoveredPeripherals[deviceID] else {
            return
        }
        centralManager.stopScan()
        connectedPeripheral = peripheral
        peripheral.delegate = self
        let name = displayName(for: peripheral, advertisementName: nil)
        connectionState = .connecting(name)
        centralManager.connect(peripheral, options: [
            CBConnectPeripheralOptionNotifyOnDisconnectionKey: true,
        ])
    }

    func stop() {
        wantsScanning = false
        centralManager.stopScan()
        if let connectedPeripheral {
            centralManager.cancelPeripheralConnection(connectedPeripheral)
        }
        connectedPeripheral = nil
        connectionState = .idle
    }

    private func beginScanningIfPossible() {
        switch centralManager.state {
        case .poweredOn:
            connectionState = .scanning
            centralManager.scanForPeripherals(
                withServices: [Self.heartRateService],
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
        advertisementName: String?
    ) -> String {
        advertisementName ?? peripheral.name ?? L("svc.ble.defaultDeviceName")
    }
}

extension BluetoothHeartRateService: @preconcurrency CBCentralManagerDelegate {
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
        let advertisementName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let name = displayName(for: peripheral, advertisementName: advertisementName)
        discoveredPeripherals[peripheral.identifier] = peripheral
        let device = Device(id: peripheral.identifier, name: name, rssi: RSSI.intValue)
        if let index = devices.firstIndex(where: { $0.id == device.id }) {
            devices[index] = device
        } else {
            devices.append(device)
            devices.sort { $0.rssi > $1.rssi }
        }

        let normalizedName = name.lowercased()
        if !didAutoConnectFitbit,
           normalizedName.contains("fitbit"),
           normalizedName.contains("air")
        {
            didAutoConnectFitbit = true
            connect(to: peripheral.identifier)
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didConnect peripheral: CBPeripheral
    ) {
        connectedPeripheral = peripheral
        peripheral.delegate = self
        peripheral.discoverServices([Self.heartRateService])
    }

    func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: (any Error)?
    ) {
        connectionState = .failed(L("svc.ble.connectFailed"))
        connectedPeripheral = nil
        if wantsScanning {
            beginScanningIfPossible()
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: (any Error)?
    ) {
        connectedPeripheral = nil
        if wantsScanning {
            connectionState = .failed(L("svc.ble.disconnectedReconnecting"))
            beginScanningIfPossible()
        } else {
            connectionState = .idle
        }
    }
}

extension BluetoothHeartRateService: @preconcurrency CBPeripheralDelegate {
    func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverServices error: (any Error)?
    ) {
        guard error == nil,
              let service = peripheral.services?.first(where: {
                  $0.uuid == Self.heartRateService
              })
        else {
            connectionState = .failed(L("svc.ble.noHeartRateService"))
            return
        }
        peripheral.discoverCharacteristics(
            [Self.heartRateMeasurement],
            for: service
        )
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: (any Error)?
    ) {
        guard error == nil,
              let characteristic = service.characteristics?.first(where: {
                  $0.uuid == Self.heartRateMeasurement
              })
        else {
            connectionState = .failed(L("svc.ble.noNotifyChannel"))
            return
        }
        peripheral.setNotifyValue(true, for: characteristic)
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: (any Error)?
    ) {
        if error != nil || !characteristic.isNotifying {
            connectionState = .failed(L("svc.ble.subscribeFailed"))
            return
        }
        connectionState = .connected(
            displayName(for: peripheral, advertisementName: nil)
        )
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: (any Error)?
    ) {
        guard error == nil,
              characteristic.uuid == Self.heartRateMeasurement,
              let value = characteristic.value,
              let measurement = BluetoothHeartRateMeasurement.parse(value)
        else {
            return
        }
        onMeasurement?(
            measurement,
            Date(),
            displayName(for: peripheral, advertisementName: nil)
        )
    }
}
