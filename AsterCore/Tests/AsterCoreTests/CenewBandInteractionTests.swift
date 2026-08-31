import Testing

@testable import AsterCore

@Suite("LuckRing management interactions")
struct CenewBandInteractionTests {
    @Test("idle offers scan and remembered-device reconnect, but no device actions")
    func idleControls() {
        let state = CenewBandInteractionState(
            phase: .idle,
            hasRememberedDevice: true
        )

        #expect(state.canScan)
        #expect(state.canReconnect)
        #expect(state.canStopScan == false)
        #expect(state.canDisconnect == false)
        #expect(state.canSync == false)
        #expect(state.canMeasure == false)
        #expect(state.canRefreshBattery == false)
    }

    @Test("scanning exposes only stop, while Bluetooth unavailable exposes no scan action")
    func scanControls() {
        let scanning = CenewBandInteractionState(
            phase: .scanning,
            hasRememberedDevice: true
        )
        #expect(scanning.canScan == false)
        #expect(scanning.canReconnect == false)
        #expect(scanning.canStopScan)

        let unavailable = CenewBandInteractionState(
            phase: .bluetoothUnavailable,
            hasRememberedDevice: true
        )
        #expect(unavailable.canScan == false)
        #expect(unavailable.canReconnect == false)
        #expect(unavailable.canStopScan == false)
    }

    @Test("connected enables one device operation at a time and always allows disconnect")
    func connectedControls() {
        let ready = CenewBandInteractionState(phase: .connected)
        #expect(ready.canSync)
        #expect(ready.canMeasure)
        #expect(ready.canRefreshBattery)
        #expect(ready.canDisconnect)

        let measuring = CenewBandInteractionState(
            phase: .connected,
            measurement: .measuring(.heartRate)
        )
        #expect(measuring.canSync == false)
        #expect(measuring.canMeasure == false)
        #expect(measuring.canRefreshBattery == false)
        #expect(measuring.canStopMeasurement)
        #expect(measuring.canDisconnect)
    }

    @Test("a timed-out measurement can be retried without reconnecting")
    func measurementRetry() {
        let state = CenewBandInteractionState(
            phase: .connected,
            measurement: .timedOut(.bloodOxygen)
        )

        #expect(state.canMeasure)
        #expect(state.canSync)
        #expect(state.canStopMeasurement == false)
    }

    @Test("history sync exposes deterministic progress and blocks competing commands")
    func syncProgress() {
        let progress = CenewBandHistoryProgress(
            completedCount: 1,
            totalCount: 4,
            currentDataType: CenewDataType.sleep
        )
        let state = CenewBandInteractionState(
            phase: .syncing,
            historyProgress: progress
        )

        #expect(progress.currentItemNumber == 2)
        #expect(progress.fractionCompleted == 0.25)
        #expect(state.canSync == false)
        #expect(state.canMeasure == false)
        #expect(state.canRefreshBattery == false)
        #expect(state.canDisconnect)
    }
}
