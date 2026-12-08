import XCTest
@testable import ClicksmithCore

/// Records actions instead of posting events.
private final class RecordingPerformer: ActionPerforming {
    var performed: [ButtonAction] = []
    func perform(_ action: ButtonAction) { performed.append(action) }
}

final class PressDispatcherTests: XCTestCase {
    private let dpi = KnownDevices.rivalDPI                          // report 1, byte 1, 0x20
    private let back = ButtonID(reportID: 1, byteIndex: 1, mask: 0x08)
    private let ms: UInt64 = 1_000_000

    private func watched(_ button: ButtonID, _ action: ButtonAction) -> WatchedButton {
        WatchedButton(button: button, action: action, mappingID: UUID())
    }

    private var volumeUp: ButtonAction { ButtonAction(kind: .mediaKey, mediaKey: .volumeUp) }
    private var screenshot: ButtonAction { .sending(.screenshot) }

    private let idle: [UInt8] = [1, 0x00, 0, 0, 0, 0, 0]
    private let dpiDown: [UInt8] = [1, 0x20, 0, 0, 0, 0, 0]

    func testPressFiresOnceOnRisingEdge() {
        let rec = RecordingPerformer()
        let d = PressDispatcher(performer: rec, repeatGuardMs: 50)
        let w = [watched(dpi, volumeUp)]
        XCTAssertTrue(d.handle(w, reportID: 1, report: dpiDown, previous: idle, now: 1 * ms))
        // Held with movement: no new edge.
        XCTAssertFalse(d.handle(w, reportID: 1, report: [1, 0x20, 4, 0, 0xFF, 0, 0], previous: dpiDown, now: 400 * ms))
        // Release does not fire.
        XCTAssertFalse(d.handle(w, reportID: 1, report: idle, previous: dpiDown, now: 500 * ms))
        XCTAssertEqual(rec.performed, [volumeUp])
    }

    func testQuickDeliberateRepeatsAllFire() {
        // Volume Up three times, ~120 ms apart: the 2.0 default of 250 ms dropped two of them.
        let rec = RecordingPerformer()
        let d = PressDispatcher(performer: rec, repeatGuardMs: EngineSettings().duplicateGuardMs)
        let w = [watched(dpi, volumeUp)]
        for i: UInt64 in 0..<3 {
            d.handle(w, reportID: 1, report: dpiDown, previous: idle, now: (1 + i * 120) * ms)
        }
        XCTAssertEqual(rec.performed.count, 3)
    }

    func testContactBounceIsSwallowed() {
        let rec = RecordingPerformer()
        let d = PressDispatcher(performer: rec, repeatGuardMs: 50)
        let w = [watched(dpi, volumeUp)]
        d.handle(w, reportID: 1, report: dpiDown, previous: idle, now: 100 * ms)
        d.handle(w, reportID: 1, report: dpiDown, previous: idle, now: 104 * ms)   // bounce 4 ms later
        XCTAssertEqual(rec.performed.count, 1)
    }

    func testRepeatGuardIsPerButton() {
        let rec = RecordingPerformer()
        let d = PressDispatcher(performer: rec, repeatGuardMs: 250)
        let w = [watched(dpi, volumeUp), watched(back, screenshot)]
        d.handle(w, reportID: 1, report: [1, 0x28, 0, 0, 0, 0, 0], previous: idle, now: 10 * ms)
        XCTAssertEqual(rec.performed, [volumeUp, screenshot], "both buttons pressed in one report both fire")
    }

    func testInactiveDispatcherFiresNothing() {
        let rec = RecordingPerformer()
        let d = PressDispatcher(performer: rec, repeatGuardMs: 0)
        d.active = false
        XCTAssertFalse(d.handle([watched(dpi, volumeUp)], reportID: 1, report: dpiDown, previous: idle, now: ms))
        XCTAssertTrue(rec.performed.isEmpty)
    }

    func testOtherButtonsAndReportsIgnored() {
        let rec = RecordingPerformer()
        let d = PressDispatcher(performer: rec, repeatGuardMs: 0)
        let w = [watched(dpi, volumeUp)]
        d.handle(w, reportID: 1, report: [1, 0x01, 0, 0, 0, 0, 0], previous: idle, now: ms)  // left click
        d.handle(w, reportID: 2, report: [2, 0x20, 0, 0, 0, 0, 0], previous: idle, now: ms)  // other report ID
        d.handle(w, reportID: 1, report: [1], previous: [1], now: ms)                       // too short
        d.handle(w, reportID: 1, report: [], previous: [], now: ms)                         // empty
        XCTAssertTrue(rec.performed.isEmpty)
    }

    func testReportIDZeroWithPrefixedIDByte() {
        let presses = ReportRouter.presses([watched(dpi, volumeUp)], reportID: 0, report: dpiDown, previous: idle)
        XCTAssertEqual(presses.map(\.button), [dpi])
    }

    func testChangingRepeatGuardTakesEffect() {
        let rec = RecordingPerformer()
        let d = PressDispatcher(performer: rec, repeatGuardMs: 1000)
        let w = [watched(dpi, volumeUp)]
        d.handle(w, reportID: 1, report: dpiDown, previous: idle, now: 1 * ms)
        d.handle(w, reportID: 1, report: dpiDown, previous: idle, now: 200 * ms)
        XCTAssertEqual(rec.performed.count, 1)
        d.setRepeatGuard(ms: 50)
        XCTAssertEqual(d.pressGuard.intervalMs, 50)
        d.handle(w, reportID: 1, report: dpiDown, previous: idle, now: 400 * ms)
        XCTAssertEqual(rec.performed.count, 2)
    }

    func testRouterAgreesWithEdgeDetector() {
        // The engine's pointer path and the reference EdgeDetector must agree on every step.
        var detector = EdgeDetector(button: dpi)
        var rng = SplitMix64(seed: 0xC11C)
        var previous = idle
        _ = detector.process(reportID: 1, bytes: previous)
        for _ in 0..<5_000 {
            var next = previous
            next[1] = UInt8(truncatingIfNeeded: rng.next()) & 0x3F
            next[2] = UInt8(truncatingIfNeeded: rng.next())
            let expected = detector.process(reportID: 1, bytes: next)
            let routed = !ReportRouter.presses([watched(dpi, volumeUp)], reportID: 1, report: next, previous: previous).isEmpty
            XCTAssertEqual(routed, expected)
            previous = next
        }
    }
}

/// Small deterministic generator so fuzz-style tests are repeatable.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
