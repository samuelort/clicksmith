import AppKit
import SwiftUI
import ClicksmithCore

/// Owns the main window: a standard sidebar window (NavigationSplitView) with a unified
/// toolbar. Settings have their own window (`SettingsWindowController`, ⌘,). Onboarding is
/// shown inside the main window.
final class MainWindowController: NSObject, NSWindowDelegate {
    static let shared = MainWindowController()
    private var window: NSWindow?
    var isVisible: Bool { window?.isVisible ?? false }

    func show(_ tab: SidebarItem? = nil) {
        if let tab { AppState.shared.selection = tab }
        if window == nil {
            window = makeWindow()
            AppLog.step("Window created")
        }
        AppWindows.willShow()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        AppLog.step("Window shown")
    }

    private func makeWindow() -> NSWindow {
        let host = NSHostingController(rootView: RootView())
        host.sizingOptions = [.minSize]
        let w = NSWindow(contentViewController: host)
        w.title = "Clicksmith"
        w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        w.titleVisibility = .hidden
        w.toolbarStyle = .unified
        if #available(macOS 14.0, *) {
            // SwiftUI owns the toolbar: the sidebar toggle and, on macOS 26, the glass toolbar.
            host.sceneBridgingOptions = [.toolbars]
        } else {
            // macOS 13: an empty unified toolbar gives the standard title bar height, so the
            // sidebar material runs to the top like in Mail and Notes.
            let toolbar = NSToolbar(identifier: "ClicksmithMain")
            toolbar.displayMode = .iconOnly
            w.toolbar = toolbar
        }
        w.tabbingMode = .disallowed
        w.setContentSize(NSSize(width: 960, height: 640))
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.center()
        w.setFrameAutosaveName("ClicksmithMainWindow.v22")
        return w
    }

    func windowWillClose(_ notification: Notification) {
        AppWindows.didClose(except: window)
    }
}

/// Activation policy and the main-thread watchdog follow the app's windows: regular (Dock icon,
/// menu bar, reliable keyboard focus) while any window is open, back to the user's choice after.
enum AppWindows {
    static func willShow() {
        MainThreadWatchdog.shared.start()
        AppState.shared.refreshStatus()
        NSApp.setActivationPolicy(.regular)
    }

    /// Call from `windowWillClose`; `closing` is still visible at that point.
    static func didClose(except closing: NSWindow?) {
        let othersOpen = MainWindowController.shared.isVisibleWindow(other: closing)
            || SettingsWindowController.shared.isVisibleWindow(other: closing)
        guard !othersOpen else { return }
        MainThreadWatchdog.shared.stop()
        if !AppState.shared.config.settings.showDockIcon {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}

extension MainWindowController {
    func isVisibleWindow(other closing: NSWindow?) -> Bool {
        guard let window, window !== closing else { return false }
        return window.isVisible
    }
}

struct RootView: View {
    @ObservedObject private var state = AppState.shared

    var body: some View {
        Group {
            if state.config.settings.onboardingCompleted {
                MainView()
            } else {
                OnboardingView()
                    .background(Palette.canvas.ignoresSafeArea())
            }
        }
        .tint(Color.ember)
        .frame(minWidth: 860, minHeight: 560)
    }
}
