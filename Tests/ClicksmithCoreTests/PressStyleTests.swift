import XCTest
@testable import ClicksmithCore

/// Records everything the dispatcher asks for, and plays the pointer.
private final class StylePerformer: ActionPerforming {
    enum Call: Equatable {
        case perform(ButtonAction)
        case replay(Int)
        case modifiers(ModifierKeys, Bool)
        case showRing(Int)
        case hideRing(Int?)
    }

    var calls: [Call] = []
    var pointer = PointerPosition(x: 500, y: 500)

    func perform(_ action: ButtonAction) { calls.append(.perform(action)) }
    func replayClick(button: Int) { calls.append(.replay(button)) }
    func setModifiers(_ keys: ModifierKeys, down: Bool) { calls.append(.modifiers(keys, down)) }
    func showRing(token: Int, items: [ButtonAction], at: PointerPosition) { calls.append(.showRing(items.count)) }
    func hideRing(token: Int, chosen: Int?) { calls.append(.hideRing(chosen)) }
    func pointerLocation() -> PointerPosition { pointer }
}

final class PressStyleTests: XCTestCase {
    private let back = ButtonID(reportID: 1, byteIndex: 1, mask: 0x08)
    private let ms: UInt64 = 1_000_000
    private let idle: [UInt8] = [1, 0x00, 0, 0]
    private let down: [UInt8] = [1, 0x08, 0, 0]
    private let downWithLeft: [UInt8] = [1, 0x09, 0, 0]

    private let goBack = ButtonAction.sending(KeyShortcut(keyCode: 33, command: true, keyName: "["))
    private let missionControl = ButtonAction.sending(KeyShortcut(keyCode: 126, control: true, keyName: "↑"))
    private let screenshot = ButtonAction.sending(.screenshot)
    private let play = ButtonAction(kind: .mediaKey, mediaKey: .playPause)
    private let mute = ButtonAction(kind: .mediaKey, mediaKey: .mute)
    private let cmd = ModifierKeys(command: true)

    private func setup(_ styles: PressStyles, press: ButtonAction? = nil, replay: Int? = nil)
        -> (PressDispatcher, StylePerformer, [WatchedButton]) {
        let rec = StylePerformer()
        let d = PressDispatcher(performer: rec, repeatGuardMs: 50)
        d.timing = PressTiming(doublePressMs: 300, holdMs: 400, swipeDistance: 40, bounceMs: 50)
        let w = [WatchedButton(button: back, action: press ?? goBack, mappingID: UUID(), styles: styles, replayButton: replay)]
        return (d, rec, w)
    }

    private func pressAt(_ d: PressDispatcher, _ w: [WatchedButton], _ t: UInt64) {
        d.handle(w, reportID: 1, report: down, previous: idle, now: t * ms)
    }

    private func releaseAt(_ d: PressDispatcher, _ w: [WatchedButton], _ t: UInt64) {
        d.handle(w, reportID: 1, report: idle, previous: down, now: t * ms)
    }

    // MARK: Plain buttons are unchanged

    func testButtonWithoutStylesStillFiresOnPress() {
        let (d, rec, _) = setup(.empty)
        let w = [WatchedButton(button: back, action: goBack, mappingID: UUID())]
        pressAt(d, w, 0)
        XCTAssertEqual(rec.calls, [.perform(goBack)])
        XCTAssertNil(d.nextDeadline)
    }

    // MARK: Double press

    func testSinglePressWaitsForTheDoublePressWindow() {
        let (d, rec, w) = setup(PressStyles(doublePress: screenshot))
        pressAt(d, w, 0)
        releaseAt(d, w, 80)
        XCTAssertEqual(rec.calls, [], "nothing fires while a second press may still come")
        XCTAssertEqual(d.nextDeadline, 380 * ms)
        d.tick(now: 379 * ms)
        XCTAssertEqual(rec.calls, [])
        d.tick(now: 380 * ms)
        XCTAssertEqual(rec.calls, [.perform(goBack)])
        XCTAssertFalse(d.hasPendingStyles)
    }

    func testDoublePressFiresOnSecondPressAndNotTheSingle() {
        let (d, rec, w) = setup(PressStyles(doublePress: screenshot))
        pressAt(d, w, 0)
        releaseAt(d, w, 80)
        pressAt(d, w, 200)
        XCTAssertEqual(rec.calls, [.perform(screenshot)])
        releaseAt(d, w, 260)
        d.tick(now: 1000 * ms)
        XCTAssertEqual(rec.calls, [.perform(screenshot)])
        XCTAssertFalse(d.hasPendingStyles)
    }

    func testBounceRightAfterReleaseIsNotADoublePress() {
        let (d, rec, w) = setup(PressStyles(doublePress: screenshot))
        pressAt(d, w, 0)
        releaseAt(d, w, 80)
        pressAt(d, w, 90)       // 10 ms after release: contact bounce
        releaseAt(d, w, 95)
        d.tick(now: 380 * ms)
        XCTAssertEqual(rec.calls, [.perform(goBack)])
    }

    func testOriginalClickIsReplayedOnSinglePressWhenWanted() {
        let (d, rec, w) = setup(PressStyles(doublePress: screenshot), press: ButtonAction(kind: .nothing), replay: 3)
        pressAt(d, w, 0)
        releaseAt(d, w, 50)
        d.tick(now: 350 * ms)
        XCTAssertEqual(rec.calls, [.replay(3)])
    }

    // MARK: Long press

    func testLongPressFiresAtHoldTimeAndTapStillWorks() {
        let (d, rec, w) = setup(PressStyles(hold: HoldStyle(kind: .action, action: missionControl)))
        pressAt(d, w, 0)
        XCTAssertEqual(d.nextDeadline, 400 * ms)
        d.tick(now: 400 * ms)
        XCTAssertEqual(rec.calls, [.perform(missionControl)])
        releaseAt(d, w, 700)
        XCTAssertEqual(rec.calls, [.perform(missionControl)], "letting go after a long press does nothing more")

        rec.calls = []
        pressAt(d, w, 1000)
        releaseAt(d, w, 1100)
        XCTAssertEqual(rec.calls, [.perform(goBack)], "a short press is still the plain press")
    }

    // MARK: Hold as modifier keys

    func testHoldAsModifierPressesAndReleasesKeys() {
        let (d, rec, w) = setup(PressStyles(hold: HoldStyle(kind: .modifiers, modifiers: cmd)))
        pressAt(d, w, 0)
        XCTAssertEqual(rec.calls, [.modifiers(cmd, true)])
        // Left click while held: ⌘-click. Letting go is then not a tap.
        d.handle(w, reportID: 1, report: downWithLeft, previous: down, now: 100 * ms)
        d.handle(w, reportID: 1, report: down, previous: downWithLeft, now: 150 * ms)
        releaseAt(d, w, 200)
        XCTAssertEqual(rec.calls, [.modifiers(cmd, true), .modifiers(cmd, false)])
    }

    func testQuickTapOfModifierButtonIsStillAPress() {
        let (d, rec, w) = setup(PressStyles(hold: HoldStyle(kind: .modifiers, modifiers: cmd)))
        pressAt(d, w, 0)
        releaseAt(d, w, 120)
        XCTAssertEqual(rec.calls, [.modifiers(cmd, true), .modifiers(cmd, false), .perform(goBack)])
    }

    func testPausingMidHoldReleasesModifiers() {
        let (d, rec, w) = setup(PressStyles(hold: HoldStyle(kind: .modifiers, modifiers: cmd)))
        pressAt(d, w, 0)
        d.active = false
        XCTAssertEqual(rec.calls, [.modifiers(cmd, true), .modifiers(cmd, false)])
        XCTAssertFalse(d.hasPendingStyles)
    }

    func testDisconnectMidHoldReleasesModifiers() {
        let (d, rec, w) = setup(PressStyles(hold: HoldStyle(kind: .modifiers, modifiers: cmd)))
        d.handle(w, device: 7, reportID: 1, report: down, previous: idle, now: 0)
        d.cancelStyles(device: 8)
        XCTAssertEqual(rec.calls.count, 1, "another mouse leaving changes nothing")
        d.cancelStyles(device: 7)
        XCTAssertEqual(rec.calls, [.modifiers(cmd, true), .modifiers(cmd, false)])
    }

    func testReleaseIsSeenEvenAfterTheMappingWasRemoved() {
        // A config change mid-hold (an app switch) leaves the watch list without the button.
        let (d, rec, w) = setup(PressStyles(hold: HoldStyle(kind: .modifiers, modifiers: cmd)))
        pressAt(d, w, 0)
        d.handle([], reportID: 1, report: idle, previous: down, now: 500 * ms)
        XCTAssertEqual(rec.calls, [.modifiers(cmd, true), .modifiers(cmd, false)])
    }

    // MARK: Hold and swipe

    func testSwipeDirectionPicksTheAction() {
        let swipes = [SwipeBinding(direction: .up, action: missionControl), SwipeBinding(direction: .left, action: play)]
        let (d, rec, w) = setup(PressStyles(hold: HoldStyle(kind: .swipe, swipes: swipes)))
        rec.pointer = PointerPosition(x: 500, y: 500)
        pressAt(d, w, 0)
        rec.pointer = PointerPosition(x: 505, y: 420)   // up (CoreGraphics y grows downwards)
        releaseAt(d, w, 300)
        XCTAssertEqual(rec.calls, [.perform(missionControl)])

        rec.calls = []
        rec.pointer = PointerPosition(x: 500, y: 500)
        pressAt(d, w, 1000)
        rec.pointer = PointerPosition(x: 430, y: 510)   // left
        releaseAt(d, w, 1200)
        XCTAssertEqual(rec.calls, [.perform(play)])

        rec.calls = []
        rec.pointer = PointerPosition(x: 500, y: 500)
        pressAt(d, w, 2000)
        rec.pointer = PointerPosition(x: 500, y: 580)   // down: not set up, so nothing
        releaseAt(d, w, 2200)
        XCTAssertEqual(rec.calls, [])

        rec.pointer = PointerPosition(x: 500, y: 500)
        pressAt(d, w, 3000)
        rec.pointer = PointerPosition(x: 510, y: 495)   // barely moved: a plain press
        releaseAt(d, w, 3100)
        XCTAssertEqual(rec.calls, [.perform(goBack)])
    }

    // MARK: Action ring

    func testRingOpensAfterHoldAndPicksTheSlotUnderThePointer() {
        let items = [missionControl, play, screenshot, mute]   // top, right, bottom, left
        let (d, rec, w) = setup(PressStyles(hold: HoldStyle(kind: .ring, ring: items)))
        pressAt(d, w, 0)
        d.tick(now: 400 * ms)
        XCTAssertEqual(rec.calls, [.showRing(4)])
        rec.pointer = PointerPosition(x: 580, y: 505)    // to the right
        releaseAt(d, w, 900)
        XCTAssertEqual(rec.calls, [.showRing(4), .hideRing(1), .perform(play)])
    }

    func testLettingGoInTheRingCentreCancels() {
        let (d, rec, w) = setup(PressStyles(hold: HoldStyle(kind: .ring, ring: [missionControl, play])))
        pressAt(d, w, 0)
        d.tick(now: 450 * ms)
        rec.pointer = PointerPosition(x: 510, y: 505)
        releaseAt(d, w, 900)
        XCTAssertEqual(rec.calls, [.showRing(2), .hideRing(nil)])
    }

    func testQuickPressOnRingButtonIsAPlainPress() {
        let (d, rec, w) = setup(PressStyles(hold: HoldStyle(kind: .ring, ring: [missionControl, play])))
        pressAt(d, w, 0)
        releaseAt(d, w, 150)
        XCTAssertEqual(rec.calls, [.perform(goBack)])
    }

    // MARK: Geometry

    func testRingSlotsGoClockwiseFromTheTop() {
        XCTAssertEqual(PointerGeometry.ringSlot(dx: 0, dyUp: 50, count: 4, deadZone: 20), 0)
        XCTAssertEqual(PointerGeometry.ringSlot(dx: 50, dyUp: 0, count: 4, deadZone: 20), 1)
        XCTAssertEqual(PointerGeometry.ringSlot(dx: 0, dyUp: -50, count: 4, deadZone: 20), 2)
        XCTAssertEqual(PointerGeometry.ringSlot(dx: -50, dyUp: 0, count: 4, deadZone: 20), 3)
        XCTAssertEqual(PointerGeometry.ringSlot(dx: -5, dyUp: 50, count: 4, deadZone: 20), 0, "just left of top is still top")
        XCTAssertNil(PointerGeometry.ringSlot(dx: 5, dyUp: 5, count: 4, deadZone: 20))
        XCTAssertEqual(PointerGeometry.ringSlot(dx: 40, dyUp: 40, count: 8, deadZone: 20), 1)
    }

    func testSwipeNeedsTheThreshold() {
        XCTAssertNil(PointerGeometry.swipe(dx: 20, dyUp: 20, threshold: 40))
        XCTAssertEqual(PointerGeometry.swipe(dx: 50, dyUp: 20, threshold: 40), .right)
        XCTAssertEqual(PointerGeometry.swipe(dx: -10, dyUp: -60, threshold: 40), .down)
    }

    // MARK: Config

    func testStylesSurviveRoundTripAndOldFilesStillLoad() throws {
        var m = ButtonMapping(device: KnownDevices.rival, deviceName: "Rival", button: back, label: "Back",
                              systemButtonNumber: 3, defaultAction: goBack)
        m.styles = PressStyles(doublePress: screenshot,
                               hold: HoldStyle(kind: .ring, ring: [missionControl, play, mute]))
        let data = try JSONEncoder().encode(ClicksmithConfig(mappings: [m]))
        let back2 = try JSONDecoder().decode(ClicksmithConfig.self, from: data)
        XCTAssertEqual(back2.mappings.first?.styles, m.styles)

        // A 2.0 mapping has no "styles" key at all.
        let old = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","device":{"vendorID":4152,"productID":6202},"deviceName":"Rival","button":{"reportID":1,"byteIndex":1,"mask":8},"label":"Back","defaultAction":{"kind":"shortcut","blockOriginal":false,"shortcut":{"keyCode":33,"command":true,"shift":false,"option":false,"control":false,"function":false,"keyName":"["}},"overrides":[],"enabled":true}"#
        let decoded = try JSONDecoder().decode(ButtonMapping.self, from: Data(old.utf8))
        XCTAssertNil(decoded.styles)
        XCTAssertFalse(decoded.usesPressStyles)
    }

    func testCompiledConfigBlocksStyledButtonsAndReplaysWhenWanted() {
        var m = ButtonMapping(device: KnownDevices.rival, deviceName: "Rival", button: back, label: "Back",
                              systemButtonNumber: 3, defaultAction: nil)
        m.styles = PressStyles(doublePress: screenshot)
        let c = CompiledConfig(ClicksmithConfig(mappings: [m]))
        XCTAssertEqual(c.suppressedSystemButtons(bundleID: nil), [3])
        let w = c.watched(for: KnownDevices.rival, bundleID: nil)
        XCTAssertEqual(w.count, 1)
        XCTAssertEqual(w.first?.replayButton, 3, "no press action: single press keeps the normal Back")
        XCTAssertEqual(w.first?.action.kind, ActionKind.nothing)
    }

    func testLeftAndRightClickNeverGetStyles() {
        var m = ButtonMapping(device: KnownDevices.rival, deviceName: "Rival", button: ButtonID(reportID: 1, byteIndex: 1, mask: 1),
                              label: "Left Click", systemButtonNumber: 0, defaultAction: nil)
        m.styles = PressStyles(doublePress: screenshot)
        let c = CompiledConfig(ClicksmithConfig(mappings: [m]))
        XCTAssertTrue(c.watched(for: KnownDevices.rival, bundleID: nil).isEmpty)
        XCTAssertTrue(c.suppressedSystemButtons(bundleID: nil).isEmpty)
    }

    func testAppOverrideStylesReplaceTheDefault() {
        var m = ButtonMapping(device: KnownDevices.rival, deviceName: "Rival", button: back, label: "Back",
                              systemButtonNumber: 3, defaultAction: goBack)
        m.styles = PressStyles(doublePress: screenshot)
        m.overrides = [AppOverride(bundleID: "com.apple.Safari", appName: "Safari", action: play)]
        XCTAssertTrue(m.behavior(forBundleID: nil).usesStyles)
        XCTAssertFalse(m.behavior(forBundleID: "com.apple.Safari").usesStyles)
        m.overrides[0].styles = PressStyles(hold: HoldStyle(kind: .action, action: mute))
        XCTAssertEqual(m.behavior(forBundleID: "com.apple.Safari").styles.hold.kind, .action)
    }

    func testValidation() {
        XCTAssertNil(PressStyles.empty.problem)
        XCTAssertNotNil(PressStyles(hold: HoldStyle(kind: .ring, ring: [play])).problem)
        XCTAssertNotNil(PressStyles(hold: HoldStyle(kind: .modifiers, modifiers: ModifierKeys())).problem)
        XCTAssertNotNil(PressStyles(hold: HoldStyle(kind: .swipe)).problem)
        XCTAssertNil(PressStyles(hold: HoldStyle(kind: .swipe, swipes: [SwipeBinding(direction: .up, action: play)])).problem)
    }
}
