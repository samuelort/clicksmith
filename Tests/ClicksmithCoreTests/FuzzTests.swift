import XCTest
@testable import ClicksmithCore

/// Malformed input must never crash the core, and nothing malformed may be accepted as a configuration.
final class FuzzTests: XCTestCase {
    func testRandomReportsNeverCrashRouterOrLearner() {
        var rng = SplitMix64(seed: 2_1_0)
        let buttons = (0..<8).map { bit in
            WatchedButton(button: ButtonID(reportID: UInt8(bit % 3), byteIndex: bit, mask: UInt8(1 << bit)),
                          action: ButtonAction(kind: .nothing), mappingID: UUID())
        }
        var tracker = VolatilityTracker()
        var learner = ButtonLearner()
        var previous: [UInt8] = []
        for _ in 0..<20_000 {
            let length = Int(rng.next() % 12)              // includes empty and 1-byte reports
            let report = (0..<length).map { _ in UInt8(truncatingIfNeeded: rng.next()) }
            let reportID = UInt8(rng.next() % 4)
            _ = ReportRouter.presses(buttons, reportID: reportID, report: report, previous: previous)
            let start = reportID == 0 ? 0 : 1
            if report.count > start {
                for i in start..<report.count where i < previous.count && previous[i] != report[i] {
                    tracker.observe(reportID: reportID, byte: i, old: previous[i], new: report[i])
                }
            }
            _ = learner.observe(reportID: reportID, previous: previous, current: report, tracker: tracker)
            previous = report
        }
    }

    func testMutatedConfigsAreRejectedOrValid() throws {
        let seedConfig = #"{"schemaVersion":2,"settings":{"duplicateGuardMs":50},"mappings":[{"id":"0B0E2F3A-1111-4C5D-8E9F-000000000001","device":{"vendorID":273,"productID":6258},"deviceName":"Rival","button":{"reportID":1,"byteIndex":1,"mask":32},"label":"DPI","enabled":true,"defaultAction":{"kind":"typeText","blockOriginal":false,"text":"hej"},"overrides":[]}]}"#
        let base = Array(seedConfig.utf8)
        XCTAssertNoThrow(try ConfigCodec.decode(Data(base)))
        var rng = SplitMix64(seed: 0xF022)
        var accepted = 0
        for _ in 0..<3_000 {
            var bytes = base
            for _ in 0..<(1 + Int(rng.next() % 4)) {
                let i = Int(rng.next() % UInt64(bytes.count))
                switch rng.next() % 3 {
                case 0: bytes[i] = UInt8(truncatingIfNeeded: rng.next())
                case 1: bytes.remove(at: i)
                default: bytes.insert(UInt8(truncatingIfNeeded: rng.next()), at: i)
                }
                if bytes.isEmpty { break }
            }
            // Either it throws, or what it returns passes validation on its own.
            if let c = try? ConfigCodec.decode(Data(bytes)) {
                accepted += 1
                XCTAssertNoThrow(try ConfigCodec.validate(c))
                XCTAssertEqual(c.schemaVersion, ClicksmithConfig.currentSchemaVersion)
            }
        }
        XCTAssertLessThan(accepted, 3_000)
    }
}
