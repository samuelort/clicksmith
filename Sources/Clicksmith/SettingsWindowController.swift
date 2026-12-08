import AppKit
import SwiftUI

/// The standard Mac Settings window (⌘,): a toolbar of tabs, the window titled after the
/// selected tab and resizing to fit it, like Safari's or Mail's settings. Built on
/// NSTabViewController so it works the same on macOS 13 to 26 from a plain AppKit app.
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()
    private var window: NSWindow?
    private var tabs: SettingsTabViewController?

    func show(_ tab: SettingsTab? = nil) {
        if window == nil { makeWindow() }
        if let tab { tabs?.select(tab) }
        AppWindows.willShow()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func isVisibleWindow(other closing: NSWindow?) -> Bool {
        guard let window, window !== closing else { return false }
        return window.isVisible
    }

    private func makeWindow() {
        let tabs = SettingsTabViewController()
        let w = NSWindow(contentViewController: tabs)
        w.styleMask = [.titled, .closable, .miniaturizable]
        w.toolbarStyle = .preference
        w.tabbingMode = .disallowed
        w.isReleasedWhenClosed = false
        w.delegate = self
        tabs.window = w
        tabs.select(.general)
        w.center()
        self.tabs = tabs
        window = w
        AppLog.step("Settings window created")
    }

    func windowWillClose(_ notification: Notification) {
        AppWindows.didClose(except: window)
    }
}

/// One toolbar tab per `SettingsTab`, each a SwiftUI page at its own size.
private final class SettingsTabViewController: NSTabViewController {
    weak var window: NSWindow?

    override init(nibName: NSNib.Name?, bundle: Bundle?) {
        super.init(nibName: nibName, bundle: bundle)
        tabStyle = .toolbar
        transitionOptions = [.crossfade, .allowUserInteraction]
        canPropagateSelectedChildViewControllerTitle = false
        for tab in SettingsTab.allCases {
            let host = NSHostingController(rootView: SettingsPage(tab: tab))
            host.sizingOptions = [.preferredContentSize]
            let item = NSTabViewItem(viewController: host)
            item.label = tab.title
            item.identifier = tab.rawValue
            item.image = NSImage(systemSymbolName: tab.icon, accessibilityDescription: tab.title)
            addTabViewItem(item)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func select(_ tab: SettingsTab) {
        guard let index = SettingsTab.allCases.firstIndex(of: tab) else { return }
        selectedTabViewItemIndex = index
        window?.title = tab.title
    }

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        if let id = tabViewItem?.identifier as? String, let tab = SettingsTab(rawValue: id) {
            window?.title = tab.title
        }
    }
}

/// Fixed width like system settings windows; height follows the page.
private struct SettingsPage: View {
    let tab: SettingsTab

    var body: some View {
        Group {
            switch tab {
            case .general: GeneralSettingsView().frame(height: 600)
            case .permissions: PermissionsView().frame(height: 520)
            case .diagnostics: DiagnosticsView().frame(height: 600)
            case .about: AboutView().frame(height: 380)
            }
        }
        .frame(width: 620)
        .tint(Color.ember)
    }
}
