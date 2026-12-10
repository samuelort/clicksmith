import Foundation

// The press half of the input hot path, kept free of IOKit and CoreGraphics so it can be
// tested with recorded reports. The engine feeds it raw HID reports; it decides which
// watched buttons were just pressed and hands their actions to an `ActionPerforming`.

/// Carries out a button's action. The engine's implementation posts CGEvents; tests record calls.
/// Everything after `perform` is for 3.0 press styles and has a do-nothing default.
public protocol ActionPerforming: AnyObject {
    func perform(_ action: ButtonAction)
    /// Clicks a standard button (2 middle, 3 back…) again, after press styles blocked it.
    func replayClick(button: Int)
    /// Presses or releases modifier keys, for a button held as modifier keys.
    func setModifiers(_ keys: ModifierKeys, down: Bool)
    /// Opens the action ring centred on `at`; `hideRing` with the same token closes it.
    func showRing(token: Int, items: [ButtonAction], at: PointerPosition)
    /// Closes the ring. `chosen` is the slot that fired, or nil when nothing was picked.
    func hideRing(token: Int, chosen: Int?)
    /// Where the pointer is now, for swipes and the ring.
    func pointerLocation() -> PointerPosition
}

public extension ActionPerforming {
    func replayClick(button: Int) {}
    func setModifiers(_ keys: ModifierKeys, down: Bool) {}
    func showRing(token: Int, items: [ButtonAction], at: PointerPosition) {}
    func hideRing(token: Int, chosen: Int?) {}
    func pointerLocation() -> PointerPosition { .zero }
}

public enum ReportRouter {
    /// Does this report belong to `button`'s report? Same rule as `ReportMatcher`, without arrays.
    @inline(__always)
    public static func matches(_ button: ButtonID, reportID: UInt8, firstByte: UInt8) -> Bool {
        button.reportID == reportID || (reportID == 0 && firstByte == button.reportID)
    }

    /// Is `button` down in `report`, and was it down in `previous`? Only for a matching report.
    @inline(__always)
    public static func state(_ button: ButtonID, reportID: UInt8, report: UnsafePointer<UInt8>,
                             previous: UnsafePointer<UInt8>, count: Int) -> (now: Bool, before: Bool)? {
        guard count > 0, button.byteIndex < count, matches(button, reportID: reportID, firstByte: report[0]) else { return nil }
        return ((report[button.byteIndex] & button.mask) != 0, (previous[button.byteIndex] & button.mask) != 0)
    }

    /// Calls `body` for every watched button whose bit rose between `previous` and `report`.
    /// `count` is the number of valid bytes in both buffers. Never allocates.
    @inline(__always)
    public static func forEachPress(_ watched: [WatchedButton], reportID: UInt8,
                                    report: UnsafePointer<UInt8>, previous: UnsafePointer<UInt8>,
                                    count: Int, _ body: (WatchedButton) -> Void) {
        guard count > 0 else { return }
        for w in watched {
            let b = w.button
            guard b.byteIndex < count, matches(b, reportID: reportID, firstByte: report[0]) else { continue }
            if (report[b.byteIndex] & b.mask) != 0 && (previous[b.byteIndex] & b.mask) == 0 {
                body(w)
            }
        }
    }

    /// Array form for tests and tools.
    public static func presses(_ watched: [WatchedButton], reportID: UInt8,
                               report: [UInt8], previous: [UInt8]) -> [WatchedButton] {
        let n = min(report.count, previous.count)
        var out: [WatchedButton] = []
        report.withUnsafeBufferPointer { r in
            previous.withUnsafeBufferPointer { p in
                guard let rb = r.baseAddress, let pb = p.baseAddress else { return }
                forEachPress(watched, reportID: reportID, report: rb, previous: pb, count: n) { out.append($0) }
            }
        }
        return out
    }
}

/// Turns presses into actions: edge detection, then the per-button repeat guard, then the action.
/// 3.0: buttons with press styles go through a `PressStyleMachine` instead, which also needs
/// releases and the clock (`tick`).
/// Not thread-safe: owned by the engine's input thread, which is the only thread that calls it.
public final class PressDispatcher {
    public let performer: ActionPerforming
    public private(set) var pressGuard: PressGuard
    /// False while paused or emergency-paused: reports are still tracked, nothing fires.
    public var active = true {
        didSet { if !active { cancelStyles() } }
    }
    public var timing = PressTiming()

    private struct MachineKey: Hashable {
        let device: Int
        let button: ButtonID
    }

    /// Styled buttons in the middle of a press, double-press window or hold. A machine keeps the
    /// configuration it started with until it is idle again, so switching apps mid-hold (as a
    /// ⌘-click in the Dock does) never strands a modifier key.
    private var machines: [MachineKey: PressStyleMachine] = [:]
    /// When each styled button was last let go, so bounce is caught across machines.
    private var lastRelease: [MachineKey: UInt64] = [:]
    private var nextToken = 1

    public init(performer: ActionPerforming, repeatGuardMs: Int) {
        self.performer = performer
        pressGuard = PressGuard(intervalMs: repeatGuardMs)
    }

    /// Is any styled button mid-gesture?
    public var hasPendingStyles: Bool { !machines.isEmpty }

    /// Earliest time `tick` must run, in the same clock as `now`. Nil when nothing is timed.
    public var nextDeadline: UInt64? {
        var best: UInt64?
        for (_, m) in machines {
            if let d = m.deadline, d < (best ?? .max) { best = d }
        }
        return best
    }

    /// Runs timed decisions that are due: the double-press window ending, the hold time passing.
    public func tick(now: UInt64) {
        guard !machines.isEmpty else { return }
        for (key, m) in machines {
            m.tick(now: now, performer: performer)
            if m.isIdle { machines[key] = nil }
        }
    }

    /// Ends every gesture in progress without firing: modifier keys up, ring closed.
    public func cancelStyles() {
        for (_, m) in machines { m.cancel(performer: performer) }
        machines.removeAll()
    }

    /// Ends the gestures on one device, for when it disconnects mid-hold.
    public func cancelStyles(device: Int) {
        for (key, m) in machines where key.device == device {
            m.cancel(performer: performer)
            machines[key] = nil
        }
    }

    /// 3.0 path for one report: releases and other-button presses for machines on `device`,
    /// then new presses of styled buttons. Returns true if anything was handed to a machine.
    @inline(__always)
    private func handleStyles(_ watched: [WatchedButton], device: Int, reportID: UInt8, report: UnsafePointer<UInt8>,
                              previous: UnsafePointer<UInt8>, count: Int, now: UInt64) -> Bool {
        var touched = false
        if !machines.isEmpty {
            for (key, m) in machines where key.device == device {
                let b = key.button
                guard let s = ReportRouter.state(b, reportID: reportID, report: report, previous: previous, count: count) else { continue }
                if s.before && !s.now {
                    m.release(now: now, performer: performer)
                    lastRelease[key] = now
                    touched = true
                } else if (report[b.byteIndex] & ~previous[b.byteIndex] & ~b.mask) != 0 {
                    m.otherButtonPressed()
                }
                if m.isIdle { machines[key] = nil }
            }
        }
        for w in watched where w.usesStyles {
            guard let s = ReportRouter.state(w.button, reportID: reportID, report: report, previous: previous, count: count),
                  s.now && !s.before else { continue }
            let key = MachineKey(device: device, button: w.button)
            let m: PressStyleMachine
            if let existing = machines[key] {
                m = existing
            } else {
                m = PressStyleMachine(button: w, timing: timing, token: nextToken, lastRelease: lastRelease[key])
                nextToken &+= 1
                machines[key] = m
            }
            m.press(now: now, performer: performer)
            if m.isIdle { machines[key] = nil }
            touched = true
        }
        return touched
    }

    public func setRepeatGuard(ms: Int) {
        guard ms != pressGuard.intervalMs else { return }
        pressGuard = PressGuard(intervalMs: ms)
    }

    /// Fires the actions of watched buttons pressed in this report. Returns true if any fired.
    /// `device` tells apart several mice for press styles; any stable number per device works.
    @inline(__always) @discardableResult
    public func handle(_ watched: [WatchedButton], device: Int = 0, reportID: UInt8, report: UnsafePointer<UInt8>,
                       previous: UnsafePointer<UInt8>, count: Int, now: UInt64) -> Bool {
        guard active, !watched.isEmpty || !machines.isEmpty else { return false }
        var fired = false
        ReportRouter.forEachPress(watched, reportID: reportID, report: report, previous: previous, count: count) { w in
            guard !w.usesStyles, pressGuard.allow(w.button, now: now) else { return }
            performer.perform(w.action)
            fired = true
        }
        if !machines.isEmpty || watched.contains(where: \.usesStyles) {
            if handleStyles(watched, device: device, reportID: reportID, report: report, previous: previous,
                            count: count, now: now) { fired = true }
        }
        return fired
    }

    /// Array form for tests.
    @discardableResult
    public func handle(_ watched: [WatchedButton], device: Int = 0, reportID: UInt8, report: [UInt8], previous: [UInt8],
                       now: UInt64) -> Bool {
        let n = min(report.count, previous.count)
        return report.withUnsafeBufferPointer { r in
            previous.withUnsafeBufferPointer { p in
                guard let rb = r.baseAddress, let pb = p.baseAddress else { return false }
                return handle(watched, device: device, reportID: reportID, report: rb, previous: pb, count: n, now: now)
            }
        }
    }
}
