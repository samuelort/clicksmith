import Foundation

// The press half of the input hot path, kept free of IOKit and CoreGraphics so it can be
// tested with recorded reports. The engine feeds it raw HID reports; it decides which
// watched buttons were just pressed and hands their actions to an `ActionPerforming`.

/// Carries out a button's action. The engine's implementation posts CGEvents; tests record calls.
public protocol ActionPerforming: AnyObject {
    func perform(_ action: ButtonAction)
}

public enum ReportRouter {
    /// Does this report belong to `button`'s report? Same rule as `ReportMatcher`, without arrays.
    @inline(__always)
    public static func matches(_ button: ButtonID, reportID: UInt8, firstByte: UInt8) -> Bool {
        button.reportID == reportID || (reportID == 0 && firstByte == button.reportID)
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
/// Not thread-safe: owned by the engine's input thread, which is the only thread that calls it.
public final class PressDispatcher {
    public let performer: ActionPerforming
    public private(set) var pressGuard: PressGuard
    /// False while paused or emergency-paused: reports are still tracked, nothing fires.
    public var active = true

    public init(performer: ActionPerforming, repeatGuardMs: Int) {
        self.performer = performer
        pressGuard = PressGuard(intervalMs: repeatGuardMs)
    }

    public func setRepeatGuard(ms: Int) {
        guard ms != pressGuard.intervalMs else { return }
        pressGuard = PressGuard(intervalMs: ms)
    }

    /// Fires the actions of watched buttons pressed in this report. Returns true if any fired.
    @inline(__always) @discardableResult
    public func handle(_ watched: [WatchedButton], reportID: UInt8, report: UnsafePointer<UInt8>,
                       previous: UnsafePointer<UInt8>, count: Int, now: UInt64) -> Bool {
        guard active, !watched.isEmpty else { return false }
        var fired = false
        ReportRouter.forEachPress(watched, reportID: reportID, report: report, previous: previous, count: count) { w in
            guard pressGuard.allow(w.button, now: now) else { return }
            performer.perform(w.action)
            fired = true
        }
        return fired
    }

    /// Array form for tests.
    @discardableResult
    public func handle(_ watched: [WatchedButton], reportID: UInt8, report: [UInt8], previous: [UInt8],
                       now: UInt64) -> Bool {
        let n = min(report.count, previous.count)
        return report.withUnsafeBufferPointer { r in
            previous.withUnsafeBufferPointer { p in
                guard let rb = r.baseAddress, let pb = p.baseAddress else { return false }
                return handle(watched, reportID: reportID, report: rb, previous: pb, count: n, now: now)
            }
        }
    }
}
