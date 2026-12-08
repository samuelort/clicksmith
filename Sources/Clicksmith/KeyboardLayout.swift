import AppKit
import Carbon.HIToolbox
import ClicksmithCore

/// Names keys the way the user's current keyboard layout prints them.
///
/// Clicksmith stores and posts shortcuts by virtual key code (a physical key position), which is
/// what macOS apps receive. `KeyNames` in Core only knows the US (ANSI) legends, so on a Swedish
/// keyboard the key right of L showed ";" instead of "Ö", and on German "Z" and "Y" were swapped.
/// This asks the active layout (UCKeyTranslate) for the character on each key instead. Special
/// keys (arrows, F-keys, Return, Esc…) keep their symbol names from Core. Main thread only.
enum KeyboardLayout {
    /// Key codes that print a character, i.e. whose legend depends on the layout.
    /// 0–50 on ANSI/ISO minus Return, Tab and Space; 10 is the ISO key next to left
    /// Shift or below Esc (§ / <); 93–95 are the JIS ¥, _ and keypad comma keys.
    private static let characterKeys: Set<UInt16> = Set(Array(0...50).map(UInt16.init))
        .subtracting([36, 48, 49])
        .union([93, 94, 95])

    /// Keys that macOS always reports with the fn flag (F-keys, arrows, navigation block), so
    /// fn on these is not something the user pressed on purpose.
    private static let implicitFunctionKeys: Set<UInt16> = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90,
        123, 124, 125, 126, 115, 119, 116, 121, 117, 114
    ]

    private static var cache: [UInt16: String] = [:]
    private static var observing = false

    /// The label for a key in the current layout, e.g. "Ö" for key code 41 on Swedish.
    static func name(for keyCode: UInt16) -> String {
        if characterKeys.contains(keyCode), let c = character(for: keyCode) { return c }
        return KeyNames.name(for: keyCode)
    }

    /// Whether the fn flag on this key is real (the user held fn) rather than implied by macOS.
    static func isDeliberateFunction(_ flags: NSEvent.ModifierFlags, keyCode: UInt16) -> Bool {
        flags.contains(.function) && !implicitFunctionKeys.contains(keyCode)
    }

    private static func character(for keyCode: UInt16) -> String? {
        startObserving()
        if let cached = cache[keyCode] { return cached }
        guard let s = translate(keyCode) else { return nil }
        cache[keyCode] = s
        return s
    }

    private static func translate(_ keyCode: UInt16) -> String? {
        // Input methods such as Japanese Kana have no key layout data of their own;
        // the ASCII-capable layout behind them does.
        let sources = [TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
                       TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue()]
        for source in sources.compactMap({ $0 }) {
            guard let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { continue }
            let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
            var deadKeyState: UInt32 = 0
            var length = 0
            let maxLength = 4
            var chars = [UniChar](repeating: 0, count: maxLength)
            let status = data.withUnsafeBytes { buffer -> OSStatus in
                guard let layout = buffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return -1 }
                return UCKeyTranslate(layout, keyCode, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                      OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeyState,
                                      maxLength, &length, &chars)
            }
            guard status == noErr, length > 0 else { continue }
            let s = String(utf16CodeUnits: chars, count: length)
            guard s.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && !CharacterSet.whitespaces.contains($0) })
            else { continue }
            return s.uppercased(with: Locale.current)
        }
        return nil
    }

    /// Clears the cache and redraws when the user switches keyboard layout.
    private static func startObserving() {
        guard !observing else { return }
        observing = true
        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil, queue: .main) { _ in
                cache.removeAll()
                AppState.shared.objectWillChange.send()
            }
    }
}

extension KeyShortcut {
    /// The key's name in the current layout (falls back to the name saved when recording).
    var localizedKeyName: String {
        let name = KeyboardLayout.name(for: keyCode)
        return name.hasPrefix("Key ") ? keyName : name
    }

    /// Like `display`, with the key named for the current keyboard layout.
    var localizedDisplay: String { (function ? "fn " : "") + modifierSymbols + localizedKeyName }

    /// Warnings for shortcuts that macOS reserves or that are easy to regret. Apps match
    /// shortcuts by the character the layout produces, so this checks the localized key
    /// (on AZERTY, ⌘ plus the key labelled A is ⌘A, not ⌘Q).
    var localizedWarning: String? {
        let key = localizedKeyName
        let plainCommand = command && !shift && !option && !control
        switch key {
        case "Q" where plainCommand: return "⌘Q quits the active app."
        case "Q" where command && control && !shift && !option: return "⌃⌘Q locks the screen."
        case "W" where plainCommand: return "⌘W closes the active window."
        default: break
        }
        switch (keyCode, command, shift, option, control) {
        case (48, true, _, _, _): return "⌘⇥ is the app switcher."
        case (49, true, false, false, false): return "⌘Space opens Spotlight."
        case (53, true, false, true, false): return "⌥⌘⎋ opens Force Quit."
        case (51, true, false, false, false): return "⌘⌫ moves files to the Bin in Finder."
        default: break
        }
        if !command && !control && !option && !function && key.count == 1 {
            return "A single key without modifiers will type into text fields."
        }
        return nil
    }
}

extension ButtonAction {
    /// Like `display`, with shortcuts named for the current keyboard layout.
    var localizedDisplay: String {
        if kind == .shortcut, let s = shortcut { return s.localizedDisplay }
        return display
    }
}
