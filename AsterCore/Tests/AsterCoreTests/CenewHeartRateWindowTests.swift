import Foundation
import Testing

@testable import AsterCore

@Suite("LuckRing spot heart-rate stability")
struct CenewHeartRateWindowTests {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    @Test("the first five seconds are discarded as warm-up")
    func warmup() {
        var window = CenewHeartRateWindow()
        window.begin(at: start)
        for second in 0..<5 {
            window.collect(72, at: start.addingTimeInterval(Double(second)))
        }
        #expect(window.stableValue == nil)

        for offset in 0..<6 {
            window.collect(
                72 + offset % 2,
                at: start.addingTimeInterval(5 + Double(offset) / 2)
            )
        }
        #expect(window.stableValue == 72)
    }

    @Test("at least 60 percent of six samples must be within median plus or minus 8")
    func stableCluster() {
        var stable = CenewHeartRateWindow()
        stable.begin(at: start)
        [70, 71, 72, 73, 74, 110].enumerated().forEach { index, value in
            stable.collect(value, at: start.addingTimeInterval(5 + Double(index)))
        }
        #expect(stable.stableValue == 72)

        var scattered = CenewHeartRateWindow()
        scattered.begin(at: start)
        [50, 70, 90, 110, 130, 150].enumerated().forEach { index, value in
            scattered.collect(value, at: start.addingTimeInterval(5 + Double(index)))
        }
        #expect(scattered.stableValue == nil)
    }

    @Test("contact is lost after three seconds without another valid sample")
    func contactLoss() {
        var window = CenewHeartRateWindow()
        window.begin(at: start)
        window.collect(72, at: start.addingTimeInterval(1))

        #expect(!window.contactLost(at: start.addingTimeInterval(3.9)))
        #expect(window.contactLost(at: start.addingTimeInterval(4)))
    }

    @Test("out-of-range values are not valid contact or stability samples")
    func invalidValues() {
        var window = CenewHeartRateWindow()
        window.begin(at: start)
        window.collect(10, at: start.addingTimeInterval(6))
        window.collect(300, at: start.addingTimeInterval(7))

        #expect(window.stableValue == nil)
        #expect(!window.contactLost(at: start.addingTimeInterval(30)))
    }
}
