import Foundation
import ClicksmithCore

// Localization (2.2): English is the development language, Swedish the first translation.
//
// Strings live in Resources/Localization/<lang>.lproj/Localizable.strings and are copied into
// the app bundle by scripts/lib/build-steps.sh, so Bundle.main finds them with or without
// Xcode. The rules the code follows:
// - String literals in SwiftUI APIs (Text, Button, Toggle, Label, .help…) are looked up
//   automatically. Custom views take `LocalizedStringKey` for the same effect.
// - Any other UI text is built with `String(localized:)`.
// - Interpolate only strings into localized text (`\(count.formatted())`, not `\(count)`),
//   so every placeholder in a key is `%@`. scripts/check-localization.py relies on that.
// - English strings that come from ClicksmithCore (action names, media keys, button names)
//   are translated at display time with `loc(_:)`, keyed by their English text.

/// Translates an English UI string that is only known at run time (e.g. from Core).
/// Returns the English text when there is no translation.
func loc(_ english: String) -> String {
    Bundle.main.localizedString(forKey: english, value: english, table: nil)
}

extension ActionKind {
    var localizedTitle: String { loc(title) }
}

extension MediaKey {
    var localizedTitle: String { loc(title) }
}

enum LocalizedButtonName {
    /// Button names that Clicksmith itself stores as mapping labels.
    private static let known: Set<String> = [
        "Left Click", "Right Click", "Middle Click", "Back", "Forward", "DPI Button", "Top Button"
    ]

    /// Mapping labels are saved in English when Clicksmith suggested them ("Back",
    /// "Button 6"); show those in the user's language. Names the user typed stay as typed.
    static func display(_ label: String) -> String {
        if known.contains(label) { return loc(label) }
        if let n = match(label, prefix: "Button ") { return String(localized: "Button \(n)") }
        if label.hasPrefix("Extra Button (byte "), label.hasSuffix(")") {
            let numbers = label.dropFirst("Extra Button (byte ".count).dropLast()
                .components(separatedBy: ", bit ")
            if numbers.count == 2 {
                let byte = numbers[0], bit = numbers[1]
                return String(localized: "Extra Button (byte \(byte), bit \(bit))")
            }
        }
        return label
    }

    static func systemButton(_ number: Int) -> String { display(SystemButton.name(number)) }

    private static func match(_ label: String, prefix: String) -> String? {
        guard label.hasPrefix(prefix) else { return nil }
        let rest = String(label.dropFirst(prefix.count))
        return !rest.isEmpty && rest.allSatisfy(\.isNumber) ? rest : nil
    }
}

extension ButtonMapping {
    var displayLabel: String { LocalizedButtonName.display(label) }
}

extension DetectedButton {
    var displayLabel: String { LocalizedButtonName.display(suggestedLabel) }
}

extension ButtonAction {
    /// What the action does, in the user's language, with shortcuts named for the current
    /// keyboard layout.
    var localizedDisplay: String {
        switch kind {
        case .shortcut:
            return shortcut?.localizedDisplay ?? "—"
        case .mediaKey:
            return mediaKey.map { "\($0.symbol) \($0.localizedTitle)" } ?? "—"
        case .openApp:
            let name = appName ?? appBundleID ?? String(localized: "app")
            return String(localized: "Open \(name)")
        case .typeText:
            let t = (text ?? "").replacingOccurrences(of: "\n", with: " ")
            let shown = t.count > 18 ? String(t.prefix(18)) + "…" : t
            return String(localized: "Type “\(shown)”")
        case .nothing:
            return blockOriginal ? String(localized: "Disabled") : String(localized: "Default behaviour")
        }
    }

    /// `problem` from Core, translated.
    var localizedProblem: String? {
        guard let p = problem else { return nil }
        if p.hasPrefix("Text is longer than ") {
            let max = ButtonAction.maxTextLength.formatted()
            return String(localized: "Text is longer than \(max) characters.")
        }
        return loc(p)
    }
}
