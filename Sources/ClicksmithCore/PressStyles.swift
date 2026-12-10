import Foundation

// 3.0 press styles: one button, several meanings. A plain press keeps its action (the
// mapping's `defaultAction` or an app's `action`); `PressStyles` adds a double press and one
// thing that happens when the button is held: a long-press action, modifier keys held down,
// a swipe in one of four directions, or an action ring at the pointer.

/// Modifier keys that a held button keeps pressed (hold Back = ⌘ held down).
public struct ModifierKeys: Codable, Hashable, Sendable {
    public var command: Bool
    public var shift: Bool
    public var option: Bool
    public var control: Bool

    public init(command: Bool = false, shift: Bool = false, option: Bool = false, control: Bool = false) {
        self.command = command
        self.shift = shift
        self.option = option
        self.control = control
    }

    public var isEmpty: Bool { !command && !shift && !option && !control }

    public var symbols: String {
        (control ? "⌃" : "") + (option ? "⌥" : "") + (shift ? "⇧" : "") + (command ? "⌘" : "")
    }
}

/// Where the pointer went while the button was held. Screen directions: up is up.
public enum SwipeDirection: String, Codable, CaseIterable, Sendable {
    case up, down, left, right

    public var title: String {
        switch self {
        case .up: return "Swipe up"
        case .down: return "Swipe down"
        case .left: return "Swipe left"
        case .right: return "Swipe right"
        }
    }

    public var arrow: String {
        switch self {
        case .up: return "↑"
        case .down: return "↓"
        case .left: return "←"
        case .right: return "→"
        }
    }
}

public struct SwipeBinding: Codable, Hashable, Sendable {
    public var direction: SwipeDirection
    public var action: ButtonAction

    public init(direction: SwipeDirection, action: ButtonAction) {
        self.direction = direction
        self.action = action
    }
}

/// What holding the button does. Only one kind at a time, because all of them use the hold.
public enum HoldKind: String, Codable, CaseIterable, Sendable {
    case none
    /// Long press: the action fires once the button has been held for the hold time.
    case action
    /// Modifier keys are held down for as long as the button is.
    case modifiers
    /// Hold, move the pointer and let go: the direction picks the action.
    case swipe
    /// After the hold time, a ring of actions appears at the pointer. Point and let go.
    case ring

    public var title: String {
        switch self {
        case .none: return "Nothing"
        case .action: return "Long press"
        case .modifiers: return "Hold as modifier keys"
        case .swipe: return "Hold and swipe"
        case .ring: return "Action ring"
        }
    }
}

public struct HoldStyle: Codable, Hashable, Sendable {
    public static let maxRingItems = 8
    public static let minRingItems = 2

    public var kind: HoldKind
    public var action: ButtonAction?
    public var modifiers: ModifierKeys?
    public var swipes: [SwipeBinding]
    public var ring: [ButtonAction]

    public init(kind: HoldKind = .none, action: ButtonAction? = nil, modifiers: ModifierKeys? = nil,
                swipes: [SwipeBinding] = [], ring: [ButtonAction] = []) {
        self.kind = kind
        self.action = action
        self.modifiers = modifiers
        self.swipes = swipes
        self.ring = ring
    }

    public static let empty = HoldStyle()

    public func swipeAction(_ direction: SwipeDirection) -> ButtonAction? {
        swipes.first { $0.direction == direction }?.action
    }

    /// Ring entries that do something, in order. The ring shows exactly these.
    public var ringItems: [ButtonAction] { ring.filter { $0.kind != .nothing } }

    private enum CodingKeys: String, CodingKey { case kind, action, modifiers, swipes, ring }

    // Tolerant decoding, so a later version can add fields and kinds without breaking this one.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = (try? c.decodeIfPresent(HoldKind.self, forKey: .kind)) ?? HoldKind.none
        action = try c.decodeIfPresent(ButtonAction.self, forKey: .action)
        modifiers = try c.decodeIfPresent(ModifierKeys.self, forKey: .modifiers)
        swipes = try c.decodeIfPresent([SwipeBinding].self, forKey: .swipes) ?? []
        ring = try c.decodeIfPresent([ButtonAction].self, forKey: .ring) ?? []
    }
}

public struct PressStyles: Codable, Hashable, Sendable {
    /// Fires on the second press when the button is pressed twice quickly.
    public var doublePress: ButtonAction?
    public var hold: HoldStyle

    public init(doublePress: ButtonAction? = nil, hold: HoldStyle = .empty) {
        self.doublePress = doublePress
        self.hold = hold
    }

    public static let empty = PressStyles()

    public var hasDoublePress: Bool { doublePress.map { $0.kind != .nothing } ?? false }

    /// True when nothing beyond a plain press is set up; the engine then fires on press as before.
    public var isEmpty: Bool { !hasDoublePress && hold.kind == .none }

    /// Validation problem, or nil when everything set up is complete.
    public var problem: String? {
        if let d = doublePress, d.kind != .nothing, let p = d.problem { return p }
        switch hold.kind {
        case .none:
            break
        case .action:
            guard let a = hold.action, a.kind != .nothing else { return "Choose what a long press does." }
            if let p = a.problem { return p }
        case .modifiers:
            guard let m = hold.modifiers, !m.isEmpty else { return "Choose at least one modifier key to hold." }
        case .swipe:
            let used = hold.swipes.filter { $0.action.kind != .nothing }
            if used.isEmpty { return "Choose an action for at least one swipe direction." }
            if let p = used.compactMap(\.action.problem).first { return p }
        case .ring:
            let items = hold.ringItems
            if items.count < HoldStyle.minRingItems { return "Add at least two actions to the ring." }
            if items.count > HoldStyle.maxRingItems { return "The ring holds at most eight actions." }
            if let p = items.compactMap(\.problem).first { return p }
        }
        return nil
    }

    private enum CodingKeys: String, CodingKey { case doublePress, hold }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        doublePress = try c.decodeIfPresent(ButtonAction.self, forKey: .doublePress)
        hold = try c.decodeIfPresent(HoldStyle.self, forKey: .hold) ?? HoldStyle.empty
    }
}

/// Everything one button does in one context (an app, or everywhere): the plain press plus
/// the press styles. What the engine compiles for each watched button.
public struct ButtonBehavior: Hashable, Sendable {
    public var press: ButtonAction?
    public var styles: PressStyles

    public init(press: ButtonAction?, styles: PressStyles = .empty) {
        self.press = press
        self.styles = styles
    }

    public var usesStyles: Bool { !styles.isEmpty }

    /// Does this behaviour need the engine to watch the button?
    public var isActive: Bool { (press?.firesOnPress ?? false) || usesStyles }

    public var problem: String? { press?.problem ?? styles.problem }
}

/// Timing for press styles. Kept in `EngineSettings`, so it can be tuned in Settings.
public struct PressTiming: Hashable, Sendable {
    /// Longest gap between the first release and the second press of a double press.
    public var doublePressNs: UInt64
    /// How long a button must be held before the hold counts (long press, ring).
    public var holdNs: UInt64
    /// How far the pointer must move, in points, to count as a swipe or to point at a ring slot.
    public var swipeDistance: Double
    /// Presses closer than this to the previous release are contact bounce and ignored.
    public var bounceNs: UInt64
    /// Letting go of an action ring this close to its centre picks nothing.
    public var ringDeadZone: Double { 28 }

    public init(doublePressMs: Int = 300, holdMs: Int = 400, swipeDistance: Double = 40, bounceMs: Int = 50) {
        doublePressNs = UInt64(max(100, min(doublePressMs, 1000))) * 1_000_000
        holdNs = UInt64(max(150, min(holdMs, 2000))) * 1_000_000
        self.swipeDistance = max(10, swipeDistance)
        bounceNs = UInt64(max(0, min(bounceMs, 500))) * 1_000_000
    }

    public init(_ settings: EngineSettings) {
        self.init(doublePressMs: settings.doublePressMs, holdMs: settings.holdMs, bounceMs: settings.duplicateGuardMs)
    }
}

/// Picks a direction or a ring slot from how far the pointer moved. Shared by the engine (which
/// decides) and the ring on screen (which highlights), so both always agree.
public enum PointerGeometry {
    /// `dx` grows to the right, `dyUp` grows upwards. Nil inside the dead zone.
    public static func swipe(dx: Double, dyUp: Double, threshold: Double) -> SwipeDirection? {
        guard dx * dx + dyUp * dyUp >= threshold * threshold else { return nil }
        if abs(dx) >= abs(dyUp) { return dx > 0 ? .right : .left }
        return dyUp > 0 ? .up : .down
    }

    /// Ring slot under the pointer. Slot 0 is at the top, the rest follow clockwise, each
    /// centred on its angle. Nil inside the dead zone (which cancels) or with no slots.
    public static func ringSlot(dx: Double, dyUp: Double, count: Int, deadZone: Double) -> Int? {
        guard count > 0, dx * dx + dyUp * dyUp >= deadZone * deadZone else { return nil }
        // Clockwise angle from straight up, 0..<2π.
        var angle = atan2(dx, dyUp)
        if angle < 0 { angle += 2 * Double.pi }
        let slice = 2 * Double.pi / Double(count)
        return Int((angle + slice / 2) / slice) % count
    }

    /// Centre of slot `index` as a unit vector (x right, y up), for drawing the ring.
    public static func ringSlotVector(index: Int, count: Int) -> (x: Double, y: Double) {
        let angle = 2 * Double.pi * Double(index) / Double(max(count, 1))
        return (sin(angle), cos(angle))
    }
}
