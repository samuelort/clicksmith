import AppKit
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
        let visual = state.healthVisual
        guard visual != lastVisual else { return }
        lastVisual = visual
        item.button?.image = AppIcons.menuBar(visual)
        item.button?.setAccessibilityLabel(String(localized: "Clicksmith: \(state.healthTitle)"))
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        state.refreshStatus()
        menu.removeAllItems()

        menu.addItem(disabled(String(localized: "Clicksmith — \(state.healthTitle)")))
        let mice = state.connectedMice.map(\.name).joined(separator: ", ")
        menu.addItem(disabled(mice.isEmpty ? String(localized: "Mouse: none connected") : String(localized: "Mouse: \(mice)")))
        menu.addItem(disabled(String(localized: "Buttons: \(state.config.mappings.filter(\.enabled).count.formatted()) active")))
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
    @objc private func quit() { NSApp.terminate(nil) }
}
