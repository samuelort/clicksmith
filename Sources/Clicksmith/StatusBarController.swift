import AppKit
import SwiftUI
import Combine
import ClicksmithCore

/// Native NSStatusItem + NSMenu. The menu is rebuilt only when it opens; the icon changes
/// only when the engine state changes.
final class StatusBarController: NSObject, NSMenuDelegate {
    private let item: NSStatusItem
    private let state: AppState
    private var cancellables = Set<AnyCancellable>()
    private var lastVisual: EngineVisualState?
    private var lastVisible: Bool?
    private var lastPaused: Bool?

    init(state: AppState) {
        self.state = state
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        item.button?.toolTip = "Clicksmith"
        updateIcon()
        state.objectWillChange
            .debounce(for: .milliseconds(150), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.updateIcon() }
            .store(in: &cancellables)
    }

    private func updateIcon() {
        let visible = state.config.settings.showMenuBarIcon
        if visible != lastVisible {
            item.isVisible = visible
            lastVisible = visible
        }
        // A short HUD when mappings pause or resume, from any source (menu, window, ⌃⌥⌘⎋).
        let emergency = state.status?.emergencyPaused == true
        let paused = state.config.settings.paused || emergency
        if let lastPaused, lastPaused != paused { PauseHUD.shared.show(paused: paused, emergency: emergency) }
        lastPaused = paused

        let visual = state.healthVisual
        guard visual != lastVisual else { return }
        lastVisual = visual
        item.button?.image = AppIcons.menuBar(visual)
        item.button?.setAccessibilityLabel(String(localized: "Clicksmith: \(state.healthTitle)"))
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        state.refreshStatus()
        menu.removeAllItems()

        let header = NSMenuItem()
        let host = NSHostingView(rootView: MenuHeader(visual: state.healthVisual, title: state.healthTitle))
        host.frame = NSRect(x: 0, y: 0, width: 260, height: 48)
        host.autoresizingMask = [.width]
        header.view = host
        menu.addItem(header)
        let mice = state.connectedMice.map(state.nameWithBattery).joined(separator: ", ")
        menu.addItem(disabled(mice.isEmpty ? String(localized: "Mouse: none connected") : String(localized: "Mouse: \(mice)")))
        menu.addItem(disabled(String(localized: "Buttons: \(state.config.mappings.filter(\.enabled).count.formatted()) active")))
        if let last = state.lastUsedApp, last.profile != nil {
            menu.addItem(disabled(String(localized: "Profile: \(last.name)")))
        }
        menu.addItem(.separator())

        menu.addItem(action(state.config.settings.paused ? String(localized: "Resume Mappings") : String(localized: "Pause Mappings"), #selector(togglePause)))
        if state.status?.emergencyPaused == true {
            menu.addItem(action(String(localized: "Resume After Emergency Pause"), #selector(resumeEmergency)))
        }
        menu.addItem(.separator())
        menu.addItem(action(String(localized: "Open Clicksmith…"), #selector(openOverview), key: "o"))
        menu.addItem(action(String(localized: "Buttons…"), #selector(openButtons)))
        menu.addItem(action(String(localized: "Apps…"), #selector(openApps)))
        menu.addItem(action(String(localized: "Settings…"), #selector(openSettings), key: ","))
        if Updates.shared.isAvailable {
            if let version = Updates.shared.pendingVersion {
                menu.addItem(action(String(localized: "Update to Clicksmith \(version)…"), #selector(checkForUpdates)))
            } else {
                menu.addItem(action(String(localized: "Check for Updates…"), #selector(checkForUpdates)))
            }
        }
        menu.addItem(.separator())
        menu.addItem(disabled(String(localized: "The engine keeps running when you quit.")))
        menu.addItem(action(String(localized: "Quit Clicksmith"), #selector(quit), key: "q"))
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        i.isEnabled = false
        return i
    }

    private func action(_ title: String, _ selector: Selector, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        i.target = self
        return i
    }

    @objc private func togglePause() { state.setPaused(!state.config.settings.paused) }
    @objc private func resumeEmergency() { state.resumeFromEmergency() }
    @objc private func openOverview() { MainWindowController.shared.show(.overview) }
    @objc private func openButtons() { MainWindowController.shared.show(.buttons) }
    @objc private func openApps() { MainWindowController.shared.show(.apps) }
    @objc private func openSettings() { SettingsWindowController.shared.show() }
    @objc private func checkForUpdates() { Updates.shared.checkForUpdates(nil) }
    @objc private func quit() { NSApp.terminate(nil) }
}

// MARK: - Menu header

/// Icon, name and status at the top of the menu.
private struct MenuHeader: View {
    let visual: EngineVisualState
    let title: String

    var body: some View {
        HStack(spacing: 10) {
            LogoImage(size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "Clicksmith").font(.system(size: 13, weight: .semibold))
                HStack(spacing: 5) {
                    StatusDot(state: visual)
                    Text(title).font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Pause HUD

/// A rounded square in the lower middle of the screen, like the volume HUD, for 1.4 s.
/// It never takes focus or clicks.
final class PauseHUD {
    static let shared = PauseHUD()
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?
    private let size = NSSize(width: 190, height: 190)

    func show(paused: Bool, emergency: Bool) {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.contentView = NSHostingView(rootView: PauseHUDView(paused: paused, emergency: emergency))
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.midX - size.width / 2, y: f.minY + f.height * 0.18))
        }
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            panel.animator().alphaValue = 1
        }
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (emergency ? 2.4 : 1.4), execute: work)
    }

    private func hide() {
        guard let panel else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.3
            panel.animator().alphaValue = 0
        }, completionHandler: {
            panel.orderOut(nil)
        })
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .statusBar
        p.ignoresMouseEvents = true
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return p
    }
}

private struct PauseHUDView: View {
    let paused: Bool
    let emergency: Bool

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: paused ? "pause.fill" : "play.fill")
                .font(.system(size: 52, weight: .medium))
                .foregroundStyle(paused ? Color.primary : Palette.copper)
            Text(paused ? String(localized: "Paused") : String(localized: "Resumed"))
                .font(.system(size: 16, weight: .semibold))
            if emergency {
                Text("Press ⌃⌥⌘⎋ again to resume.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
            }
        }
        .frame(width: 190, height: 190)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 36, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 36, style: .continuous).strokeBorder(Palette.stone.opacity(0.2), lineWidth: 0.5))
        .accessibilityElement(children: .combine)
    }
}
