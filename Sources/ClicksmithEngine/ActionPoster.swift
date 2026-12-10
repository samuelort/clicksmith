import AppKit
import Carbon.HIToolbox
import CoreGraphics
import ClicksmithCore

/// Carries out button actions by posting native events. Runs on the input thread.
/// Shortcuts and media keys are posted inline; opening an app is handed to a background queue.
final class ActionPoster: ActionPerforming {
    private let eventSource = CGEventSource(stateID: .hidSystemState)
    private static let chunk = 20
    private let textBuffer: UnsafeMutablePointer<UniChar> = {
        let p = UnsafeMutablePointer<UniChar>.allocate(capacity: ActionPoster.chunk)
        p.initialize(repeating: 0, count: ActionPoster.chunk)
        return p
    }()

    // MARK: 3.0 press styles

    /// Clicks a standard button again at the pointer, marked so the suppression tap lets it through.
    func replayClick(button: Int) {
        let location = CGEvent(source: nil)?.location ?? .zero
        let mouseButton = CGMouseButton(rawValue: UInt32(button)) ?? .center
        for type in [CGEventType.otherMouseDown, .otherMouseUp] {
            guard let e = CGEvent(mouseEventSource: eventSource, mouseType: type, mouseCursorPosition: location,
                                  mouseButton: mouseButton) else { continue }
            e.setIntegerValueField(.mouseEventButtonNumber, value: Int64(button))
            SyntheticEvent.mark(e)
            e.post(tap: .cghidEventTap)
        }
    }

    /// Modifier keys that are down because a button is held. Kept so they all come up together.
    private var heldModifiers = CGEventFlags()

    /// Presses or releases modifier keys as flags-changed events, the way a keyboard does.
    func setModifiers(_ keys: ModifierKeys, down: Bool) {
        let keysAndFlags: [(Bool, CGKeyCode, CGEventFlags)] = [
            (keys.control, CGKeyCode(kVK_Control), .maskControl),
            (keys.option, CGKeyCode(kVK_Option), .maskAlternate),
            (keys.shift, CGKeyCode(kVK_Shift), .maskShift),
            (keys.command, CGKeyCode(kVK_Command), .maskCommand)
        ]
        for (on, code, flag) in keysAndFlags where on {
            if down { heldModifiers.insert(flag) } else { heldModifiers.remove(flag) }
            guard let e = CGEvent(keyboardEventSource: eventSource, virtualKey: code, keyDown: down) else { continue }
            e.type = .flagsChanged
            e.flags = heldModifiers
            SyntheticEvent.mark(e)
            e.post(tap: .cghidEventTap)
        }
    }

    func pointerLocation() -> PointerPosition {
        let p = CGEvent(source: nil)?.location ?? .zero
        return PointerPosition(x: Double(p.x), y: Double(p.y))
    }

    func showRing(token: Int, items: [ButtonAction], at: PointerPosition) {
        onMain { ActionRing.shared.show(token: token, items: items, at: at) }
    }

    func hideRing(token: Int, chosen: Int?) {
        onMain { ActionRing.shared.hide(token: token, chosen: chosen) }
    }

    // MARK: Actions

    func perform(_ action: ButtonAction) {
        switch action.kind {
        case .shortcut:
            if let sc = action.shortcut { postShortcut(sc) }
        case .mediaKey:
            if let m = action.mediaKey { postMediaKey(m.nxKeyType) }
        case .openApp:
            if let id = action.appBundleID { Self.openApp(id) }
        case .typeText:
            if let t = action.text { typeText(t) }
        case .nothing:
            break
        }
    }

    @inline(__always)
    private func postShortcut(_ sc: KeyShortcut) {
        guard let down = CGEvent(keyboardEventSource: eventSource, virtualKey: CGKeyCode(sc.keyCode), keyDown: true),
              let up = CGEvent(keyboardEventSource: eventSource, virtualKey: CGKeyCode(sc.keyCode), keyDown: false) else { return }
        var flags = CGEventFlags()
        if sc.command { flags.insert(.maskCommand) }
        if sc.shift { flags.insert(.maskShift) }
        if sc.option { flags.insert(.maskAlternate) }
        if sc.control { flags.insert(.maskControl) }
        if sc.function { flags.insert(.maskSecondaryFn) }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    /// Media keys are NX system-defined events (subtype 8), the same events the
    /// keyboard's play/volume/brightness keys send.
    private func postMediaKey(_ keyType: Int) {
        for down in [true, false] {
            let state = down ? 0xA : 0xB
            let data1 = (keyType << 16) | (state << 8)
            let flags = NSEvent.ModifierFlags(rawValue: UInt(state << 8))
            guard let event = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags,
                                                 timestamp: 0, windowNumber: 0, context: nil,
                                                 subtype: 8, data1: data1, data2: -1) else { return }
            event.cgEvent?.post(tap: .cghidEventTap)
        }
    }

    /// Opens an app by bundle ID only — never a path, URL or arguments.
    private static func openApp(_ bundleID: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
                EngineLog.write("Open app: \(bundleID) is not installed")
                return
            }
            // 2.0: only apps installed in an Applications or system folder.
            guard AppLocationPolicy.isAllowed(path: url.path, home: NSHomeDirectory()) else {
                EngineLog.write("Open app refused: \(bundleID) is not in an Applications folder")
                return
            }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
                if let error { EngineLog.write("Open app failed: \(error.localizedDescription)") }
            }
        }
    }

    /// Types text as Unicode keyboard events, 20 UTF-16 units per event pair.
    /// Skipped while a password field (secure input) is active. Uses one preallocated buffer.
    private func typeText(_ text: String) {
        if IsSecureEventInputEnabled() == true {
            EngineLog.write("Type text skipped: a password field (secure input) is active")
            return
        }
        var count = 0
        for unit in text.utf16 {
            textBuffer[count] = unit
            count += 1
            if count == Self.chunk { postText(count); count = 0 }
        }
        if count > 0 { postText(count) }
    }

    private func postText(_ count: Int) {
        guard let down = CGEvent(keyboardEventSource: eventSource, virtualKey: 0, keyDown: true),
              let up = CGEvent(keyboardEventSource: eventSource, virtualKey: 0, keyDown: false) else { return }
        down.keyboardSetUnicodeString(stringLength: count, unicodeString: textBuffer)
        up.keyboardSetUnicodeString(stringLength: count, unicodeString: textBuffer)
        down.flags = []
        up.flags = []
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }
}
