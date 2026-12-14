import AppKit

/// The standard Mac menu bar shown while a Clicksmith window is open: app menu with
/// Settings… (⌘,), Edit (so copy and paste work in text fields), View with ⌘1–⌘3 for the
/// sidebar sections, Window and Help. Standard items use the responder chain.
enum MainMenu {
    static func install() {
        let target = MenuTarget.shared
        let main = NSMenu()

        // Clicksmith
        let app = submenu(in: main, title: String(localized: "Clicksmith"))
        app.addItem(item(String(localized: "About Clicksmith"), #selector(MenuTarget.about), target: target))
        if Updates.shared.isAvailable {
            app.addItem(item(String(localized: "Check for Updates…"), #selector(Updates.checkForUpdates(_:)), target: Updates.shared))
        }
        app.addItem(.separator())
        app.addItem(item(String(localized: "Settings…"), #selector(MenuTarget.settings), key: ",", target: target))
        app.addItem(.separator())
        let services = NSMenu(title: String(localized: "Services"))
        let servicesItem = app.addItem(withTitle: String(localized: "Services"), action: nil, keyEquivalent: "")
        servicesItem.submenu = services
        NSApp.servicesMenu = services
        app.addItem(.separator())
        app.addItem(item(String(localized: "Hide Clicksmith"), #selector(NSApplication.hide(_:)), key: "h"))
        app.addItem(item(String(localized: "Hide Others"), #selector(NSApplication.hideOtherApplications(_:)), key: "h", modifiers: [.command, .option]))
        app.addItem(item(String(localized: "Show All"), #selector(NSApplication.unhideAllApplications(_:))))
        app.addItem(.separator())
        app.addItem(item(String(localized: "Quit Clicksmith"), #selector(NSApplication.terminate(_:)), key: "q"))

        // Edit
        let edit = submenu(in: main, title: String(localized: "Edit"))
        edit.addItem(item(String(localized: "Undo"), Selector(("undo:")), key: "z"))
        edit.addItem(item(String(localized: "Redo"), Selector(("redo:")), key: "z", modifiers: [.command, .shift]))
        edit.addItem(.separator())
        edit.addItem(item(String(localized: "Cut"), #selector(NSText.cut(_:)), key: "x"))
        edit.addItem(item(String(localized: "Copy"), #selector(NSText.copy(_:)), key: "c"))
        edit.addItem(item(String(localized: "Paste"), #selector(NSText.paste(_:)), key: "v"))
        edit.addItem(item(String(localized: "Select All"), #selector(NSText.selectAll(_:)), key: "a"))

        // View
        let view = submenu(in: main, title: String(localized: "View"))
        for (index, section) in SidebarItem.allCases.enumerated() {
            let i = item(section.title, #selector(MenuTarget.showSection(_:)), key: "\(index + 1)", target: target)
            i.representedObject = section.rawValue
            view.addItem(i)
        }
        view.addItem(.separator())
        view.addItem(item(String(localized: "Toggle Sidebar"), #selector(NSSplitViewController.toggleSidebar(_:)), key: "s", modifiers: [.command, .control]))
        view.addItem(item(String(localized: "Enter Full Screen"), #selector(NSWindow.toggleFullScreen(_:)), key: "f", modifiers: [.command, .control]))

        // Window
        let window = submenu(in: main, title: String(localized: "Window"))
        window.addItem(item(String(localized: "Minimize"), #selector(NSWindow.performMiniaturize(_:)), key: "m"))
        window.addItem(item(String(localized: "Zoom"), #selector(NSWindow.performZoom(_:))))
        window.addItem(item(String(localized: "Close"), #selector(NSWindow.performClose(_:)), key: "w"))
        window.addItem(.separator())
        window.addItem(item(String(localized: "Clicksmith"), #selector(MenuTarget.mainWindow), key: "0", target: target))
        NSApp.windowsMenu = window

        // Help
        let help = submenu(in: main, title: String(localized: "Help"))
        help.addItem(item(String(localized: "Clicksmith Help"), #selector(MenuTarget.help), target: target))
        NSApp.helpMenu = help

        NSApp.mainMenu = main
    }

    private static func submenu(in main: NSMenu, title: String) -> NSMenu {
        let menu = NSMenu(title: title)
        let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        holder.submenu = menu
        main.addItem(holder)
        return menu
    }

    private static func item(_ title: String, _ action: Selector, key: String = "",
                             modifiers: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.keyEquivalentModifierMask = modifiers
        i.target = target
        return i
    }
}

private final class MenuTarget: NSObject {
    static let shared = MenuTarget()

    @objc func about() { SettingsWindowController.shared.show(.about) }
    @objc func settings() { SettingsWindowController.shared.show() }
    @objc func mainWindow() { MainWindowController.shared.show() }
    @objc func showSection(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let section = SidebarItem(rawValue: raw) else { return }
        MainWindowController.shared.show(section)
    }
    @objc func help() {
        if let url = URL(string: "https://github.com/samuelort/clicksmith#readme") { NSWorkspace.shared.open(url) }
    }
}
