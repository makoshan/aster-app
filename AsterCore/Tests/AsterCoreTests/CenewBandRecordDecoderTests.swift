import Foundation
import Testing

@testable import AsterCore

// Adapted from PulseLoop by Saksham Bhutani and contributors at commit
// b35646d0c02329a43b447c8ef708fa9e84fc7695, licensed CC BY 4.0.
// Modified for Aster: facts-only events, direct sleep segments, conservative
// value validation, and no PulseLoop persistence or UI types.

@Suite("Cenew F618 health records")
struct CenewBandRecordDecoderTests {
    private let decoder = CenewBandRecordDecoder()
    private let base: UInt32 = 1_700_000_000
    private var baseDate: Date {
        Date(timeIntervalSince1970: TimeInterval(base))
    }

    @Test("battery preserves percent and charging state")
    func battery() {
        let events = decoder.decode(envelope(CenewDataType.battery, [85, 1]))
        #expect(events == [.battery(percent: 85, isCharging: true)])

        // 255 is not converted into a plausible-looking percentage.
        #expect(decoder.decode(envelope(CenewDataType.battery, [255, 0])).isEmpty)
    }

    @Test("firmware joins the five version bytes")
    func firmware() {
        #expect(
            decoder.decode(envelope(CenewDataType.deviceInfo, [6, 1, 2, 3, 4, 5]))
                == [.firmware(version: "1.2.3.4.5")]
        )
    }

    @Test("heart-rate history fans out with UTC Unix timestamps")
    func heartRateHistory() {
        let payload = recordEnvelope([
            bytesLE(base) + [72],
            bytesLE(base + 60) + [75],
        ])
        #expect(
            decoder.decode(envelope(CenewDataType.historicalHeartRate, payload)) == [
                .heartRate(beatsPerMinute: 72, observedAt: baseDate),
                .heartRate(
                    beatsPerMinute: 75,
                    observedAt: baseDate.addingTimeInterval(60)
                ),
            ]
        )
    }

    @Test("zero and out-of-range heart rates are absent, not health facts")
    func dropsInvalidHeartRate() {
        let payload = recordEnvelope([
            bytesLE(base) + [0],
            bytesLE(base + 60) + [255],
            bytesLE(base + 120) + [64],
        ])
        #expect(
            decoder.decode(envelope(CenewDataType.historicalHeartRate, payload)) == [
                .heartRate(
                    beatsPerMinute: 64,
                    observedAt: baseDate.addingTimeInterval(120)
                ),
            ]
        )
    }

    @Test("blood oxygen history keeps valid percentages and drops zero fillers")
    func oxygenHistory() {
        let payload = recordEnvelope([
            bytesLE(base) + [97],
            bytesLE(base + 60) + [0],
        ])
        #expect(
            decoder.decode(envelope(CenewDataType.historicalBloodOxygen, payload)) == [
                .bloodOxygen(percent: 97, observedAt: baseDate),
            ]
        )
    }

    @Test("activity reads steps and distance but does not invent calorie units")
    func activity() {
        // [start u32][steps u32][distance u24+pad][calories u24+pad]
        // [duration u24+pad]. Calories are deliberately not exposed by the event.
        var record = bytesLE(base)
        record.append(contentsOf: bytesLE(UInt32(1_234)))
        record.append(contentsOf: bytesLE24(5_000) + [0])
        record.append(contentsOf: bytesLE24(300) + [0])
        record.append(contentsOf: bytesLE24(600) + [0])
        #expect(record.count == 20)
        #expect(
            decoder.decode(
                envelope(CenewDataType.historicalActivity, recordEnvelope([record]))
            ) == [
                .activity(
                    startedAt: baseDate,
                    steps: 1_234,
                    distanceMeters: 5_000
                ),
            ]
        )
    }

    @Test("sleep becomes exact core and deep segments without inferred REM")
    func sleepSegments() throws {
        let entries: [(UInt8, UInt32)] = [
            (1, base),
            (2, base + 300),
            (4, base + 900),
        ]
        let event = try #require(
            decoder.decode(
                envelope(CenewDataType.sleep, sleepPayload(pages: [(3, entries)]))
            ).first
        )
        guard case let .sleep(session) = event else {
            Issue.record("expected sleep session")
            return
        }
        #expect(session.startedAt == baseDate)
        #expect(session.endedAt == baseDate.addingTimeInterval(900))
        #expect(session.segments == [
            .init(
                stage: .core,
                start: baseDate,
                end: baseDate.addingTimeInterval(300)
            ),
            .init(
                stage: .deep,
                start: baseDate.addingTimeInterval(300),
                end: baseDate.addingTimeInterval(900)
            ),
        ])
        #expect(session.segments.allSatisfy { $0.stage != .rem })
    }

    @Test("only firmware type 4 marks an explicit wake")
    func explicitWakeTermination() throws {
        let explicit = try #require(
            decoder.decode(
                envelope(
                    CenewDataType.sleep,
                    sleepPayload(pages: [
                        (3, [
                            (1, base),
                            (2, base + 300),
                            (4, base + 900),
                        ]),
                    ])
                )
            ).first?.sleepSession
        )
        #expect(explicit.termination == .wakeMarker)

        let truncated = try #require(
            decoder.decode(
                envelope(
                    CenewDataType.sleep,
                    sleepPayload(pages: [
                        (2, [
                            (1, base),
                            (2, base + 300),
                        ]),
                    ])
                )
            ).first?.sleepSession
        )
        #expect(truncated.termination == .streamBoundary)
    }

    @Test("movement maps to core and wake separates sessions")
    func multipleSleepSessions() {
        let first: [(UInt8, UInt32)] = [
            (1, base), (5, base + 120), (4, base + 300),
        ]
        let second: [(UInt8, UInt32)] = [
            (1, base + 3_600), (2, base + 3_720), (4, base + 3_900),
        ]
        let sessions = decoder.decode(
            envelope(
                CenewDataType.sleep,
                sleepPayload(pages: [(3, first), (3, second)])
            )
        )
        #expect(sessions.count == 2)
        #expect(sessions.compactMap(\.sleepSession).count == 2)
        #expect(
            sessions.compactMap(\.sleepSession).first?.segments
                .allSatisfy { $0.stage == .core } == true
        )
    }

    @Test("device ACK and known handshake replies are statuses, not metrics")
    func acknowledgements() {
        #expect(
            decoder.decode(
                CenewEnvelope(
                    command: .ack,
                    dataType: CenewDataType.goals,
                    payload: [1]
                )
            ) == [.commandAcknowledged(dataType: CenewDataType.goals)]
        )
        #expect(
            decoder.decode(envelope(CenewDataType.pairFinished, [1]))
                == [.commandAcknowledged(dataType: CenewDataType.pairFinished)]
        )
    }

    @Test("unknown opcodes stay identifiable without being persisted as health")
    func unknownOpcode() {
        #expect(
            decoder.decode(envelope(250, [1, 2, 3]))
                == [.unknown(dataType: 250, payload: Data([1, 2, 3]))]
        )
    }

    private func envelope(
        _ dataType: UInt8,
        _ payload: [UInt8],
        command: CenewCommandType = .send
    ) -> CenewEnvelope {
        CenewEnvelope(command: command, dataType: dataType, payload: payload)
    }

    private func recordEnvelope(_ records: [[UInt8]]) -> [UInt8] {
        bytesLE16(records.count) + [UInt8(records.count)] + records.flatMap { $0 }
    }

    private func bytesLE16(_ value: Int) -> [UInt8] {
        [UInt8(value & 0xff), UInt8((value >> 8) & 0xff)]
    }

    private func bytesLE(_ value: UInt32) -> [UInt8] {
        [
            UInt8(value & 0xff),
            UInt8((value >> 8) & 0xff),
            UInt8((value >> 16) & 0xff),
            UInt8((value >> 24) & 0xff),
        ]
    }

    private func bytesLE24(_ value: Int) -> [UInt8] {
        [
            UInt8(value & 0xff),
            UInt8((value >> 8) & 0xff),
            UInt8((value >> 16) & 0xff),
        ]
    }

    private func sleepPayload(
        pages: [(valid: Int, entries: [(UInt8, UInt32)])]
    ) -> [UInt8] {
        var result = bytesLE16(0) + [UInt8(pages.count)]
        for page in pages {
            result.append(UInt8(page.valid))
            for slot in 0..<15 {
                if slot < page.entries.count {
                    result.append(page.entries[slot].0)
                    result.append(contentsOf: bytesLE(page.entries[slot].1))
                } else {
                    result.append(contentsOf: [0, 0, 0, 0, 0])
                }
            }
        }
        return result
    }
}

private extension CenewBandEvent {
    var sleepSession: CenewSleepSession? {
        guard case let .sleep(session) = self else { return nil }
        return session
    }
}
