import Foundation

// Adapted from PulseLoop by Saksham Bhutani and contributors at commit
// b35646d0c02329a43b447c8ef708fa9e84fc7695, licensed CC BY 4.0.
// Modified for Aster: standalone value types, a narrowed four-stream history
// catalog, and deterministic polling instead of UI-owned timers.

public enum CenewBandSex: Equatable, Sendable {
    case male
    case other
}

/// Values sent directly to the paired ring so its on-device calculations use
/// the wearer's profile. This type does not perform network or cloud storage.
public struct CenewBandProfile: Equatable, Sendable {
    public let sex: CenewBandSex
    public let age: Int
    public let heightCentimeters: Int
    public let weightKilograms: Int

    public init(
        sex: CenewBandSex,
        age: Int,
        heightCentimeters: Int,
        weightKilograms: Int
    ) {
        self.sex = sex
        self.age = age
        self.heightCentimeters = heightCentimeters
        self.weightKilograms = weightKilograms
    }

    public static let anonymous = CenewBandProfile(
        sex: .other,
        age: 20,
        heightCentimeters: 170,
        weightKilograms: 65
    )
}

public struct CenewMixInfoProperty: Equatable, Sendable {
    public let type: UInt8
    public let data: [UInt8]

    public init(type: UInt8, data: [UInt8]) {
        self.type = type
        self.data = data
    }
}

/// Codec for the K6 MixInfo property bundle used during pairing and reconnect.
public enum CenewMixInfo {
    public static func encode(_ properties: [CenewMixInfoProperty]) -> [UInt8] {
        var body: [UInt8] = []
        for property in properties {
            body.append(contentsOf: littleEndian16(property.data.count + 3))
            body.append(property.type)
            body.append(contentsOf: property.data)
        }
        return littleEndian16(body.count + 1)
            + [UInt8(clamping: properties.count)]
            + body
    }

    public static func decode(_ bytes: [UInt8]) -> [CenewMixInfoProperty] {
        guard bytes.count >= 3 else { return [] }
        let count = Int(bytes[2])
        var result: [CenewMixInfoProperty] = []
        var offset = 3
        for _ in 0..<count {
            guard offset + 3 <= bytes.count else { return [] }
            let propertyLength = unsigned16(bytes, at: offset)
            let dataLength = propertyLength - 3
            guard dataLength >= 0,
                  offset + propertyLength <= bytes.count
            else { return [] }
            result.append(
                CenewMixInfoProperty(
                    type: bytes[offset + 2],
                    data: Array(bytes[(offset + 3)..<(offset + 3 + dataLength)])
                )
            )
            offset += propertyLength
        }
        return result
    }

    private static func littleEndian16(_ value: Int) -> [UInt8] {
        [UInt8(value & 0xff), UInt8((value >> 8) & 0xff)]
    }

    private static func unsigned16(_ bytes: [UInt8], at index: Int) -> Int {
        Int(bytes[index]) | (Int(bytes[index + 1]) << 8)
    }
}

public struct CenewBandCommandEncoder: Sendable {
    private var sequence: UInt8

    public init(initialSequence: UInt8 = 0) {
        sequence = initialSequence
    }

    public mutating func request(_ dataType: UInt8) -> CenewEnvelope {
        frame(command: .request, dataType: dataType, payload: [])
    }

    public mutating func startupBundle(
        profile: CenewBandProfile,
        stepGoal: Int,
        firstPair: Bool,
        date: Date = Date(),
        timeZone: TimeZone = .current,
        languageCode: UInt8 = 0
    ) -> CenewEnvelope {
        let properties = [
            CenewMixInfoProperty(
                type: CenewDataType.userInfo,
                data: Self.userInfo(profile)
            ),
            CenewMixInfoProperty(
                type: CenewDataType.time,
                data: Self.time(date: date, timeZone: timeZone)
            ),
            CenewMixInfoProperty(
                type: CenewDataType.callAlarm,
                data: [1, 0xff, 0xff, 0, 0]
            ),
            CenewMixInfoProperty(
                type: CenewDataType.language,
                data: [languageCode]
            ),
            CenewMixInfoProperty(
                type: CenewDataType.dataSwitch,
                data: [1]
            ),
            CenewMixInfoProperty(
                type: CenewDataType.goals,
                data: Self.goal(steps: stepGoal)
            ),
            CenewMixInfoProperty(
                type: CenewDataType.pairFinished,
                data: [firstPair ? 1 : 0, 0]
            ),
        ]
        return frame(
            command: .send,
            dataType: CenewDataType.mixInfo,
            payload: CenewMixInfo.encode(properties)
        )
    }

    public mutating func automaticMonitoring(
        heartRate: Bool,
        intervalMinutes: Int,
        bloodOxygen: Bool
    ) -> CenewEnvelope {
        frame(
            command: .send,
            dataType: CenewDataType.automaticHeartRate,
            payload: [
                heartRate ? 1 : 0,
                0,
                UInt8(clamping: intervalMinutes),
                bloodOxygen ? 1 : 0,
                0, 0, 0, 0,
            ]
        )
    }

    public mutating func liveHeartRate(on: Bool) -> CenewEnvelope {
        frame(
            command: .send,
            dataType: CenewDataType.heartRateControl,
            payload: [on ? 1 : 0]
        )
    }

    public mutating func liveBloodOxygen(on: Bool) -> CenewEnvelope {
        frame(
            command: .send,
            dataType: CenewDataType.liveBloodOxygen,
            payload: [on ? 1 : 0, 0, 0, 0, 0]
        )
    }

    public mutating func findDevice() -> CenewEnvelope {
        frame(
            command: .send,
            dataType: CenewDataType.findDevice,
            payload: [1]
        )
    }

    public mutating func unbind() -> CenewEnvelope {
        frame(
            command: .send,
            dataType: CenewDataType.unbind,
            payload: [1]
        )
    }

    private mutating func frame(
        command: CenewCommandType,
        dataType: UInt8,
        payload: [UInt8]
    ) -> CenewEnvelope {
        let current = sequence
        sequence &+= 1
        return CenewEnvelope(
            command: command,
            dataType: dataType,
            payload: payload,
            sequence: current
        )
    }

    private static func userInfo(_ profile: CenewBandProfile) -> [UInt8] {
        [
            0, 0, 0, 0, // local device user id; Aster does not send an account id
            profile.sex == .male ? 0 : 1,
            UInt8(clamping: max(profile.age, 1)),
            UInt8(clamping: profile.heightCentimeters),
            UInt8(clamping: profile.weightKilograms),
            0,
        ]
    }

    private static func time(date: Date, timeZone: TimeZone) -> [UInt8] {
        var bytes = littleEndian32(UInt32(max(0, date.timeIntervalSince1970)))
        let offset = UInt32(
            bitPattern: Int32(timeZone.secondsFromGMT(for: date))
        )
        bytes.append(contentsOf: littleEndian32(offset))
        bytes.append(0)
        return bytes
    }

    private static func goal(steps: Int) -> [UInt8] {
        littleEndian32(UInt32(clamping: max(0, steps)))
            + Array(repeating: 0, count: 12)
    }

    private static func littleEndian32(_ value: UInt32) -> [UInt8] {
        [
            UInt8(value & 0xff),
            UInt8((value >> 8) & 0xff),
            UInt8((value >> 16) & 0xff),
            UInt8((value >> 24) & 0xff),
        ]
    }
}

public enum CenewHistorySyncStep: Equatable, Sendable {
    case none
    case request(CenewEnvelope)
    case completed
}

public enum CenewBandSessionPhase: Equatable, Sendable {
    case idle
    case bluetoothUnavailable
    case scanning
    case connecting
    case connected
    case syncing
    case failed
}

public enum CenewBandMeasurementState: Equatable, Sendable {
    case idle
    case measuring(CenewMeasurementKind)
    case timedOut(CenewMeasurementKind)

    public var isActive: Bool {
        if case .measuring = self { return true }
        return false
    }
}

public struct CenewBandHistoryProgress: Equatable, Sendable {
    public let completedCount: Int
    public let totalCount: Int
    public let currentDataType: UInt8?

    public init(
        completedCount: Int,
        totalCount: Int,
        currentDataType: UInt8?
    ) {
        self.completedCount = max(0, completedCount)
        self.totalCount = max(0, totalCount)
        self.currentDataType = currentDataType
    }

    public var currentItemNumber: Int? {
        guard currentDataType != nil, totalCount > 0 else { return nil }
        return min(completedCount + 1, totalCount)
    }

    public var fractionCompleted: Double {
        guard totalCount > 0 else { return 0 }
        return min(1, Double(completedCount) / Double(totalCount))
    }
}

public struct CenewBandInteractionState: Equatable, Sendable {
    public let phase: CenewBandSessionPhase
    public let measurement: CenewBandMeasurementState
    public let historyProgress: CenewBandHistoryProgress?
    public let hasRememberedDevice: Bool

    public init(
        phase: CenewBandSessionPhase,
        measurement: CenewBandMeasurementState = .idle,
        historyProgress: CenewBandHistoryProgress? = nil,
        hasRememberedDevice: Bool = false
    ) {
        self.phase = phase
        self.measurement = measurement
        self.historyProgress = historyProgress
        self.hasRememberedDevice = hasRememberedDevice
    }

    public var canScan: Bool {
        phase == .idle || phase == .failed
    }

    public var canReconnect: Bool {
        canScan && hasRememberedDevice
    }

    public var canStopScan: Bool {
        phase == .scanning
    }

    public var canDisconnect: Bool {
        phase == .connecting || phase == .connected || phase == .syncing
    }

    public var canSync: Bool {
        phase == .connected && !measurement.isActive
    }

    public var canMeasure: Bool {
        phase == .connected && !measurement.isActive
    }

    public var canRefreshBattery: Bool {
        phase == .connected && !measurement.isActive
    }

    public var canStopMeasurement: Bool {
        phase == .connected && measurement.isActive
    }
}

/// Deterministic history sequencer. The protocol has no cursor or terminal
/// packet, so a matching frame switches the current item to a short settle
/// deadline; silence uses the longer stall deadline.
public struct CenewBandHistorySync: Sendable {
    public static let catalog: [UInt8] = [
        CenewDataType.historicalActivity,
        CenewDataType.sleep,
        CenewDataType.historicalHeartRate,
        CenewDataType.historicalBloodOxygen,
    ]

    public private(set) var currentType: UInt8?
    public private(set) var completedItemCount = 0
    public var totalItemCount: Int { catalogItems.count }
    public var currentItemNumber: Int? {
        guard currentType != nil else { return nil }
        return min(completedItemCount + 1, totalItemCount)
    }
    public var isRunning: Bool { currentType != nil }

    private let catalogItems: [UInt8]
    private let settleSeconds: TimeInterval
    private let stallSeconds: TimeInterval
    private var queue: [UInt8] = []
    private var deadline: Date?
    private var encoder: CenewBandCommandEncoder

    public init(
        catalog: [UInt8] = Self.catalog,
        settleSeconds: TimeInterval = 1.5,
        stallSeconds: TimeInterval = 6,
        initialSequence: UInt8 = 0
    ) {
        catalogItems = catalog
        self.settleSeconds = max(0, settleSeconds)
        self.stallSeconds = max(0, stallSeconds)
        encoder = CenewBandCommandEncoder(initialSequence: initialSequence)
    }

    public mutating func start(now: Date = Date()) -> CenewHistorySyncStep {
        guard !isRunning else { return .none }
        queue = catalogItems
        completedItemCount = 0
        return advance(now: now)
    }

    public mutating func noteReceived(dataType: UInt8, now: Date = Date()) {
        guard dataType == currentType else { return }
        deadline = now.addingTimeInterval(settleSeconds)
    }

    public mutating func poll(now: Date = Date()) -> CenewHistorySyncStep {
        guard isRunning, let deadline, now >= deadline else { return .none }
        return advance(now: now)
    }

    public mutating func cancel() {
        queue.removeAll()
        currentType = nil
        deadline = nil
        completedItemCount = 0
    }

    private mutating func advance(now: Date) -> CenewHistorySyncStep {
        if currentType != nil {
            completedItemCount += 1
        }
        guard !queue.isEmpty else {
            currentType = nil
            deadline = nil
            return .completed
        }
        let next = queue.removeFirst()
        currentType = next
        deadline = now.addingTimeInterval(stallSeconds)
        return .request(encoder.request(next))
    }
}
