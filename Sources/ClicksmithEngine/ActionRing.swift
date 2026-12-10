import AppKit
import SwiftUI
import ClicksmithCore

// 3.0: the action ring. Hold a button set to "Action ring" and a ring of actions opens at the
// pointer; move towards one and let go. The input thread decides what fires (with
// `PointerGeometry.ringSlot`); this window only shows the ring and highlights the slot under
// the pointer with the same geometry, so what lights up is what fires.
//
// It never takes focus or clicks, joins every Space and full-screen app, and is drawn in Liquid
// Glass on macOS 26 with a material disc before.

@MainActor
final class ActionRing {
    static let shared = ActionRing()

    private var panel: NSPanel?
    private let model = RingModel()
    private var token: Int?
    private var hideWork: DispatchWorkItem?

    static let diameter: CGFloat = 248

    func show(token: Int, items: [ButtonAction], at point: PointerPosition) {
        hideWork?.cancel()
        self.token = token
        // CoreGraphics puts the origin at the top left of the main display; AppKit at the bottom left.
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let center = NSPoint(x: point.x, y: Double(primaryHeight) - point.y)
        model.items = items.map(RingItem.init)
        model.center = center
        model.chosen = nil
        model.visible = true

        let panel = self.panel ?? makePanel()
        self.panel = panel
        let d = Self.diameter
        panel.setFrame(NSRect(x: center.x - d / 2, y: center.y - d / 2, width: d, height: d), display: false)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = reduceMotion ? 0 : 0.12
            panel.animator().alphaValue = 1
        }
    }

    func hide(token: Int, chosen: Int?) {
        guard token == self.token, panel != nil else { return }
        self.token = nil
        model.chosen = chosen
        model.visible = false
        // A short beat on the chosen slot, then fade.
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.fadeOut() }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (chosen == nil ? 0 : 0.12), execute: work)
    }

    private func fadeOut() {
        guard let panel else { return }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = reduceMotion ? 0 : 0.18
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                // A new ring may have opened while this one faded.
                if self?.token == nil { self?.panel?.orderOut(nil) }
            }
        })
    }

    private func makePanel() -> NSPanel {
        let d = Self.diameter
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: d, height: d), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .popUpMenu
        p.ignoresMouseEvents = true
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.contentView = NSHostingView(rootView: RingView(model: model))
        return p
    }
}

// MARK: - Model

@MainActor
final class RingModel: ObservableObject {
    @Published var items: [RingItem] = []
    @Published var center = NSPoint.zero
    @Published var chosen: Int?
    @Published var visible = false
}

struct RingItem: Identifiable {
    let id = UUID()
    let symbol: String?
    /// The app's icon for "Open app", looked up once when the ring opens.
    let icon: NSImage?
    let label: String

    init(_ action: ButtonAction) {
        var appIcon: NSImage?
        if action.kind == .openApp, let bundleID = action.appBundleID,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            appIcon = NSWorkspace.shared.icon(forFile: url.path)
        }
        icon = appIcon
        switch action.kind {
        case .shortcut:
            symbol = "keyboard"
            label = action.shortcut?.display ?? ""
        case .mediaKey:
            symbol = action.mediaKey.map(RingItem.symbol(for:)) ?? "playpause"
            label = action.mediaKey.map { RingItem.localized($0.title) } ?? ""
        case .openApp:
            symbol = appIcon == nil ? "app" : nil
            label = action.appName ?? action.appBundleID ?? ""
        case .typeText:
            symbol = "text.cursor"
            let t = (action.text ?? "").replacingOccurrences(of: "\n", with: " ")
            label = "“" + (t.count > 12 ? String(t.prefix(12)) + "…" : t) + "”"
        case .nothing:
            symbol = "nosign"
            label = ""
        }
    }

    /// The engine bundle carries the app's translations, keyed by the English text.
    static func localized(_ english: String) -> String {
        Bundle.main.localizedString(forKey: english, value: english, table: nil)
    }

    static func symbol(for key: MediaKey) -> String {
        switch key {
        case .playPause: return "playpause.fill"
        case .next: return "forward.fill"
        case .previous: return "backward.fill"
        case .volumeUp: return "speaker.wave.3.fill"
        case .volumeDown: return "speaker.wave.1.fill"
        case .mute: return "speaker.slash.fill"
        case .brightnessUp: return "sun.max.fill"
        case .brightnessDown: return "sun.min.fill"
        }
    }
}

// MARK: - View

private enum RingColors {
    /// Copper and glow from the app's palette (light, dark).
    static let copper = dynamic((160, 96, 58), (212, 152, 112))
    static let glow = dynamic((217, 138, 61), (240, 173, 98))

    private static func dynamic(_ light: (CGFloat, CGFloat, CGFloat), _ dark: (CGFloat, CGFloat, CGFloat)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = isDark ? dark : light
            return NSColor(srgbRed: c.0 / 255, green: c.1 / 255, blue: c.2 / 255, alpha: 1)
        })
    }
}

private struct RingView: View {
    @ObservedObject var model: RingModel

    private let d = ActionRing.diameter
    private var outer: CGFloat { d / 2 - 6 }
    private let inner: CGFloat = 30
    private var labelRadius: CGFloat { (outer + inner) / 2 + 6 }
    private let deadZone = PressTiming().ringDeadZone

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !model.visible)) { _ in
            let selected = model.visible ? hovered() : model.chosen
            ZStack {
                disc
                ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                    wedge(index: index, selected: selected == index)
                    label(item, index: index, selected: selected == index)
                }
                Circle()
                    .strokeBorder(Color.primary.opacity(0.18), lineWidth: 1)
                    .frame(width: inner * 2, height: inner * 2)
                Circle()
                    .fill(selected == nil ? RingColors.glow : Color.primary.opacity(0.25))
                    .frame(width: 8, height: 8)
                    .shadow(color: selected == nil ? RingColors.glow : .clear, radius: 5)
            }
            .frame(width: d, height: d)
        }
        .accessibilityHidden(true)
    }

    /// Same rule as the engine: offset from the centre, up is positive.
    private func hovered() -> Int? {
        let p = NSEvent.mouseLocation
        return PointerGeometry.ringSlot(dx: Double(p.x - model.center.x), dyUp: Double(p.y - model.center.y),
                                        count: model.items.count, deadZone: deadZone)
    }

    @ViewBuilder private var disc: some View {
        let shape = Circle().inset(by: 6)
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: shape)
        } else {
            shape.fill(.regularMaterial).overlay(shape.stroke(Color.primary.opacity(0.12), lineWidth: 0.5))
        }
        #else
        shape.fill(.regularMaterial).overlay(shape.stroke(Color.primary.opacity(0.12), lineWidth: 0.5))
        #endif
    }

    private func wedge(index: Int, selected: Bool) -> some View {
        let count = max(model.items.count, 1)
        return RingWedge(index: index, count: count, inner: inner + 4, outer: outer - 4)
            .fill(selected ? RingColors.copper.opacity(0.32) : Color.clear)
            .overlay(RingWedge(index: index, count: count, inner: inner + 4, outer: outer - 4)
                .stroke(selected ? RingColors.glow : Color.clear, lineWidth: 1.5))
            .animation(.easeOut(duration: 0.08), value: selected)
    }

    private func label(_ item: RingItem, index: Int, selected: Bool) -> some View {
        let v = PointerGeometry.ringSlotVector(index: index, count: max(model.items.count, 1))
        return VStack(spacing: 3) {
            if let icon = item.icon {
                Image(nsImage: icon).resizable().frame(width: 24, height: 24)
            } else if let symbol = item.symbol {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(selected ? RingColors.glow : Color.primary)
            }
            Text(item.label)
                .font(.system(size: 10.5, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: 64)
                .foregroundStyle(selected ? Color.primary : Color.secondary)
        }
        .offset(x: CGFloat(v.x) * labelRadius, y: -CGFloat(v.y) * labelRadius)
    }
}

/// One slice of the ring, centred on its slot's angle (slot 0 at the top, clockwise).
private struct RingWedge: Shape {
    let index: Int
    let count: Int
    let inner: CGFloat
    let outer: CGFloat

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let slice = 2 * Double.pi / Double(count)
        let gap = count > 1 ? 0.035 : 0
        // SwiftUI angles: 0 is to the right and grow clockwise (y points down), so "up" is -90°.
        let mid = -Double.pi / 2 + slice * Double(index)
        let a0 = Angle(radians: mid - slice / 2 + gap)
        let a1 = Angle(radians: mid + slice / 2 - gap)
        var p = Path()
        if count == 1 {
            p.addEllipse(in: CGRect(x: c.x - outer, y: c.y - outer, width: outer * 2, height: outer * 2))
            p.addEllipse(in: CGRect(x: c.x - inner, y: c.y - inner, width: inner * 2, height: inner * 2))
            return p
        }
        p.addArc(center: c, radius: outer, startAngle: a0, endAngle: a1, clockwise: false)
        p.addArc(center: c, radius: inner, startAngle: a1, endAngle: a0, clockwise: true)
        p.closeSubpath()
        return p
    }
}
