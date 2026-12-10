import Foundation

// 3.0 press styles at run time. Pure logic, no IOKit or CoreGraphics: the dispatcher feeds
// each styled button's presses and releases (with the input thread's clock) into a
// `PressStyleMachine`, and the machine tells the performer what to do. Timed decisions (the
// double-press window running out, the hold time passing) happen in `tick`, which the engine
// calls from a timer set to `PressDispatcher.nextDeadline`.

/// A pointer position in global screen coordinates as CoreGraphics reports them
/// (origin top left, y grows downwards).
public struct PointerPosition: Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public static let zero = PointerPosition(x: 0, y: 0)

    /// Movement from `origin` to here, with y turned so that up is positive.
    public func offset(from origin: PointerPosition) -> (dx: Double, dyUp: Double) {
        (x - origin.x, origin.y - y)
    }
}

/// Runs one styled button through tap, double press and hold.
/// Not thread-safe: owned by the dispatcher on the input thread.
public final class PressStyleMachine {
    public let button: WatchedButton
    private let timing: PressTiming

    enum Phase: Equatable {
        case idle
        /// First press is down. `used` is set when another button was pressed meanwhile
        /// (the hold acted as a modifier, so letting go is not a tap).
        case down(start: UInt64, at: PointerPosition, used: Bool)
        /// The hold has started: the long press fired, or the ring is showing.
        case held(at: PointerPosition)
        /// Released once; a second press before `until` is a double press.
        case waiting(until: UInt64)
        /// Second press of a double press (already fired) or a bounce: ignore until release.
        case swallowing
        /// Contact bounce right after the first release: ignore it and keep waiting.
        case bouncing(until: UInt64)
    }

    private(set) var phase: Phase = .idle
    private var modifiersDown = false
    private var ringToken: Int?
    /// Names this machine's ring on screen, so a late "hide" never closes a newer ring.
    private let token: Int

    /// `lastRelease` is when this button was last let go, so a bounce right after a previous
    /// machine finished is still recognised.
    public init(button: WatchedButton, timing: PressTiming, token: Int = 0, lastRelease: UInt64? = nil) {
        self.button = button
        self.timing = timing
        self.token = token
        self.lastRelease = lastRelease
    }

    private var styles: PressStyles { button.styles }
    private var hold: HoldStyle { styles.hold }

    /// True when the machine has nothing left to do and can be dropped.
    public var isIdle: Bool { phase == .idle }

    /// When the button was last let go.
    public private(set) var lastRelease: UInt64?

    /// When `tick` must run next, or nil when nothing is timed.
    public var deadline: UInt64? {
        switch phase {
        case let .down(start, _, _):
            switch hold.kind {
            case .action, .ring: return start &+ timing.holdNs
            case .none, .modifiers, .swipe: return nil
            }
        case let .waiting(until), let .bouncing(until):
            return until
        case .idle, .held, .swallowing:
            return nil
        }
    }

    private func isBounce(_ now: UInt64) -> Bool {
        guard let last = lastRelease else { return false }
        return now &- last < timing.bounceNs
    }

    // MARK: Events

    public func press(now: UInt64, performer: ActionPerforming) {
        switch phase {
        case .idle:
            if isBounce(now) {
                phase = .swallowing
                return
            }
            let at = needsPointer ? performer.pointerLocation() : .zero
            phase = .down(start: now, at: at, used: false)
            if hold.kind == .modifiers, let m = hold.modifiers, !m.isEmpty {
                performer.setModifiers(m, down: true)
                modifiersDown = true
            }
        case let .waiting(until):
            if isBounce(now) {
                phase = .bouncing(until: until)
                return
            }
            // Second press inside the window: the double press fires right away.
            phase = .swallowing
            if let d = styles.doublePress { performer.perform(d) }
        case .down, .held, .swallowing, .bouncing:
            break
        }
    }

    public func release(now: UInt64, performer: ActionPerforming) {
        defer { lastRelease = now }
        switch phase {
        case let .down(start, at, used):
            releaseModifiers(performer)
            switch hold.kind {
            case .swipe:
                let (dx, dy) = performer.pointerLocation().offset(from: at)
                if let dir = PointerGeometry.swipe(dx: dx, dyUp: dy, threshold: timing.swipeDistance) {
                    phase = .idle
                    if let a = hold.swipeAction(dir), a.kind != .nothing { performer.perform(a) }
                    return
                }
                resolveTap(now: now, performer: performer)
            case .modifiers:
                // A hold that modified another click, or lasted past the hold time, is not a tap.
                if used || now &- start >= timing.holdNs { phase = .idle } else { resolveTap(now: now, performer: performer) }
            case .none, .action, .ring:
                resolveTap(now: now, performer: performer)
            }
        case let .held(at):
            phase = .idle
            if hold.kind == .ring, let token = ringToken {
                let items = hold.ringItems
                let (dx, dy) = performer.pointerLocation().offset(from: at)
                let slot = PointerGeometry.ringSlot(dx: dx, dyUp: dy, count: items.count, deadZone: timing.ringDeadZone)
                ringToken = nil
                performer.hideRing(token: token, chosen: slot)
                if let slot { performer.perform(items[slot]) }
            }
        case .swallowing:
            phase = .idle
        case let .bouncing(until):
            phase = .waiting(until: until)
        case .idle, .waiting:
            break
        }
    }

    /// Another button went down while this one is held.
    public func otherButtonPressed() {
        if case let .down(start, at, _) = phase { phase = .down(start: start, at: at, used: true) }
    }

    public func tick(now: UInt64, performer: ActionPerforming) {
        guard let d = deadline, now >= d else { return }
        switch phase {
        case let .down(_, at, _):
            phase = .held(at: at)
            switch hold.kind {
            case .action:
                if let a = hold.action { performer.perform(a) }
            case .ring:
                ringToken = token
                performer.showRing(token: token, items: hold.ringItems, at: at)
            case .none, .modifiers, .swipe:
                break
            }
        case .waiting, .bouncing:
            // The window ran out: it was a single press. (A bounce's release is then ignored.)
            phase = .idle
            performTap(performer)
        case .idle, .held, .swallowing:
            break
        }
    }

    /// Stops whatever is in progress without firing anything: modifier keys go up, the ring
    /// closes. Used when mappings pause and when the engine shuts down.
    public func cancel(performer: ActionPerforming) {
        releaseModifiers(performer)
        if let token = ringToken {
            ringToken = nil
            performer.hideRing(token: token, chosen: nil)
        }
        phase = .idle
    }

    // MARK: Helpers

    private var needsPointer: Bool { hold.kind == .swipe || hold.kind == .ring }

    private func releaseModifiers(_ performer: ActionPerforming) {
        guard modifiersDown else { return }
        modifiersDown = false
        if let m = hold.modifiers { performer.setModifiers(m, down: false) }
    }

    private func resolveTap(now: UInt64, performer: ActionPerforming) {
        if styles.hasDoublePress {
            phase = .waiting(until: now &+ timing.doublePressNs)
        } else {
            phase = .idle
            performTap(performer)
        }
    }

    /// A plain press: the button's original click when it should still happen, then its action.
    private func performTap(_ performer: ActionPerforming) {
        if let n = button.replayButton { performer.replayClick(button: n) }
        if button.action.kind != .nothing { performer.perform(button.action) }
    }
}
