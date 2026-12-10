import SwiftUI
import ClicksmithCore

// 3.0 press styles in the mapping editor: double press, and what holding the button does
// (long press, modifier keys, hold and swipe, action ring). Shown under the plain press for
// "everywhere" and, folded away, for each app.

extension HoldKind {
    var localizedTitle: String { loc(title) }

    var symbol: String {
        switch self {
        case .none: return "minus.circle"
        case .action: return "hand.tap"
        case .modifiers: return "command"
        case .swipe: return "arrow.up.and.down.and.arrow.left.and.right"
        case .ring: return "circle.dashed"
        }
    }

    var explanation: String {
        switch self {
        case .none: return String(localized: "Holding the button works like a normal press.")
        case .action: return String(localized: "Hold the button a moment to do something else.")
        case .modifiers: return String(localized: "The keys stay down while you hold the button: hold it and click for a ⌘-click.")
        case .swipe: return String(localized: "Hold the button, move the mouse a little in one direction and let go.")
        case .ring: return String(localized: "Hold the button and a ring of actions opens at the pointer. Point at one and let go.")
        }
    }
}

extension SwipeDirection {
    var localizedTitle: String { loc(title) }
}

extension PressStyles {
    /// Small labels for the main window, in the user's language.
    var localizedBadges: [(symbol: String, text: String)] {
        var out: [(symbol: String, text: String)] = []
        if hasDoublePress { out.append((symbol: "2.circle", text: String(localized: "Double press"))) }
        switch hold.kind {
        case .none: break
        case .action: out.append((symbol: HoldKind.action.symbol, text: String(localized: "Long press")))
        case .modifiers:
            let keys = hold.modifiers?.symbols ?? ""
            out.append((symbol: HoldKind.modifiers.symbol, text: String(localized: "Hold \(keys)")))
        case .swipe: out.append((symbol: HoldKind.swipe.symbol, text: String(localized: "Swipe")))
        case .ring: out.append((symbol: HoldKind.ring.symbol, text: String(localized: "Ring")))
        }
        return out
    }

    var localizedProblem: String? { problem.map { loc($0) } }
}

/// Starting points that work right away: the Mission Control and Spaces shortcuts for swipes,
/// media keys for the ring.
enum PressStyleDefaults {
    static func swipes() -> [SwipeBinding] {
        [
            SwipeBinding(direction: .up, action: .sending(KeyShortcut(keyCode: 126, control: true))),
            SwipeBinding(direction: .down, action: .sending(KeyShortcut(keyCode: 125, control: true))),
            SwipeBinding(direction: .left, action: .sending(KeyShortcut(keyCode: 123, control: true))),
            SwipeBinding(direction: .right, action: .sending(KeyShortcut(keyCode: 124, control: true)))
        ]
    }

    static func ring() -> [ButtonAction] {
        [MediaKey.playPause, .next, .mute, .previous].map { ButtonAction(kind: .mediaKey, mediaKey: $0) }
    }
}

struct PressStylesEditor: View {
    @Binding var styles: PressStyles
    let systemButtonNumber: Int?

    private var available: Bool {
        systemButtonNumber.map { $0 >= CompiledConfig.firstStylableSystemButton } ?? true
    }

    var body: some View {
        if available {
            VStack(alignment: .leading, spacing: Space.m) {
                doublePress
                Divider()
                hold
            }
            .padding(.vertical, 2)
        } else {
            Label("Left and right click have no press styles, so dragging and selecting keep working.",
                  systemImage: "info.circle")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    // MARK: Double press

    private var hasDouble: Binding<Bool> {
        Binding(get: { styles.doublePress != nil },
                set: { styles.doublePress = $0 ? (styles.doublePress ?? ButtonAction(kind: .shortcut)) : nil })
    }

    private var doubleAction: Binding<ButtonAction> {
        Binding(get: { styles.doublePress ?? ButtonAction(kind: .shortcut) }, set: { styles.doublePress = $0 })
    }

    private var doublePress: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Toggle(isOn: hasDouble) {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Double press", systemImage: "2.circle")
                    Text("Press twice quickly. A single press then waits a moment to see if a second one comes.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.switch)
            if styles.doublePress != nil {
                ActionEditor(action: doubleAction, systemButtonNumber: nil)
                    .padding(.leading, 26)
            }
        }
    }

    // MARK: Hold

    private var holdKind: Binding<HoldKind> {
        Binding(get: { styles.hold.kind }, set: { setKind($0) })
    }

    private func setKind(_ kind: HoldKind) {
        var h = styles.hold
        h.kind = kind
        switch kind {
        case .none: break
        case .action: if h.action == nil { h.action = ButtonAction(kind: .shortcut) }
        case .modifiers: if h.modifiers?.isEmpty ?? true { h.modifiers = ModifierKeys(command: true) }
        case .swipe: if h.swipes.isEmpty { h.swipes = PressStyleDefaults.swipes() }
        case .ring: if h.ring.isEmpty { h.ring = PressStyleDefaults.ring() }
        }
        styles.hold = h
    }

    private var hold: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Picker(selection: holdKind) {
                ForEach(HoldKind.allCases, id: \.self) { k in
                    Label(k.localizedTitle, systemImage: k.symbol).tag(k)
                }
            } label: {
                Label("When held", systemImage: "hand.point.up.left")
            }
            .pickerStyle(.menu)
            Text(styles.hold.kind.explanation)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Group {
                switch styles.hold.kind {
                case .none:
                    EmptyView()
                case .action:
                    ActionEditor(action: Binding(get: { styles.hold.action ?? ButtonAction(kind: .shortcut) },
                                                 set: { styles.hold.action = $0 }),
                                 systemButtonNumber: nil)
                case .modifiers:
                    ModifierKeysPicker(keys: Binding(get: { styles.hold.modifiers ?? ModifierKeys() },
                                                     set: { styles.hold.modifiers = $0 }))
                case .swipe:
                    swipeEditor
                case .ring:
                    RingEditor(items: $styles.hold.ring)
                }
            }
            .padding(.leading, 26)
        }
    }

    private func swipeBinding(_ d: SwipeDirection) -> Binding<ButtonAction> {
        Binding(get: { styles.hold.swipeAction(d) ?? ButtonAction(kind: .nothing) },
                set: { new in
                    if let i = styles.hold.swipes.firstIndex(where: { $0.direction == d }) {
                        styles.hold.swipes[i].action = new
                    } else {
                        styles.hold.swipes.append(SwipeBinding(direction: d, action: new))
                    }
                })
    }

    private var swipeEditor: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            ForEach(SwipeDirection.allCases, id: \.self) { d in
                HStack(alignment: .top, spacing: Space.m) {
                    Text(verbatim: d.arrow)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.ember)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.ember.opacity(0.10)))
                        .accessibilityLabel(d.localizedTitle)
                    ActionEditor(action: swipeBinding(d), systemButtonNumber: nil)
                }
            }
            Text("Swipes that do nothing are ignored. Up and down open Mission Control and app windows; left and right move between Spaces.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Modifier keys

/// Four keycaps that turn on and off, in the order macOS writes them.
struct ModifierKeysPicker: View {
    @Binding var keys: ModifierKeys

    var body: some View {
        HStack(spacing: Space.s) {
            key("⌃", String(localized: "Control"), \.control)
            key("⌥", String(localized: "Option"), \.option)
            key("⇧", String(localized: "Shift"), \.shift)
            key("⌘", String(localized: "Command"), \.command)
        }
    }

    private func key(_ symbol: String, _ name: String, _ path: WritableKeyPath<ModifierKeys, Bool>) -> some View {
        let on = keys[keyPath: path]
        return Button { keys[keyPath: path].toggle() } label: {
            VStack(spacing: 2) {
                Text(verbatim: symbol).font(.system(size: 17, weight: .semibold, design: .rounded))
                Text(name).font(.caption2)
            }
            .frame(width: 62, height: 46)
            .foregroundStyle(on ? Color.ember : Color.secondary)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(on ? Color.ember.opacity(0.10) : Palette.canvas))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(on ? Color.ember : Palette.stone.opacity(0.25), lineWidth: on ? 1.5 : 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Action ring

struct RingEditor: View {
    @Binding var items: [ButtonAction]

    private func binding(_ i: Int) -> Binding<ButtonAction> {
        Binding(get: { i < items.count ? items[i] : ButtonAction(kind: .nothing) },
                set: { if i < items.count { items[i] = $0 } })
    }

    var body: some View {
        HStack(alignment: .top, spacing: Space.l) {
            RingPreview(items: items.filter { $0.kind != .nothing })
                .frame(width: 132, height: 132)
            VStack(alignment: .leading, spacing: Space.s) {
                ForEach(items.indices, id: \.self) { i in
                    HStack(alignment: .top, spacing: Space.s) {
                        Text(verbatim: "\(i + 1)")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 16, height: 22)
                        ActionEditor(action: binding(i), systemButtonNumber: nil)
                        Button {
                            DispatchQueue.main.async { if i < items.count { items.remove(at: i) } }
                        } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .disabled(items.count <= HoldStyle.minRingItems)
                        .help("Remove from the ring")
                    }
                }
                Button {
                    items.append(ButtonAction(kind: .shortcut))
                } label: { Label("Add to Ring", systemImage: "plus.circle") }
                .buttonStyle(.borderless)
                .disabled(items.count >= HoldStyle.maxRingItems)
                Text("Up to eight actions. The first sits at the top, the rest follow clockwise. Let go in the middle to cancel.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A small, still picture of the ring as it will open at the pointer.
struct RingPreview: View {
    let items: [ButtonAction]

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let r = size / 2
            ZStack {
                Circle().fill(Palette.card)
                Circle().strokeBorder(Palette.stone.opacity(0.25), lineWidth: 0.5)
                Circle().strokeBorder(Palette.stone.opacity(0.25), lineWidth: 0.5).frame(width: r * 0.42, height: r * 0.42)
                Circle().fill(Palette.glow).frame(width: 6, height: 6)
                ForEach(Array(items.enumerated()), id: \.offset) { i, a in
                    let v = PointerGeometry.ringSlotVector(index: i, count: items.count)
                    Text(a.localizedDisplay)
                        .font(.system(size: 9, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: r * 0.62)
                        .offset(x: CGFloat(v.x) * r * 0.66, y: -CGFloat(v.y) * r * 0.66)
                }
            }
            .frame(width: size, height: size)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Action ring")
        .accessibilityValue(items.map(\.localizedDisplay).joined(separator: ", "))
    }
}

/// The press styles of one mapping as small labels, for rows in the main window.
struct PressStyleBadges: View {
    let styles: PressStyles?

    var body: some View {
        if let styles, !styles.isEmpty {
            HStack(spacing: 4) {
                ForEach(Array(styles.localizedBadges.enumerated()), id: \.offset) { _, b in
                    Label(b.text, systemImage: b.symbol)
                        .labelStyle(.iconOnly)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.ember)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color.ember.opacity(0.10)))
                        .help(b.text)
                }
            }
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(styles.localizedBadges.map(\.text).joined(separator: ", "))
        }
    }
}
