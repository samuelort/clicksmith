import SwiftUI
import AppKit
import ClicksmithCore

/// Press-to-record shortcut field. Uses a local event monitor, so it only sees keys typed
/// into Clicksmith's own window while recording — no extra permission needed.
/// Esc on its own cancels recording (⎋ with modifiers can still be recorded). Holding fn is
/// recorded too, except on keys where macOS adds fn by itself (F-keys, arrows).
struct ShortcutRecorder: View {
    @Binding var shortcut: KeyShortcut?
    @Local private var recording = false
    @Local private var monitor: Any? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button(action: toggle) {
                    HStack(spacing: 6) {
                        Image(systemName: recording ? "record.circle" : "keyboard")
                        Text(recording ? String(localized: "Press a shortcut… (Esc cancels)")
                                       : (shortcut?.localizedDisplay ?? String(localized: "Record Shortcut")))
                            .font(.system(.body, design: .rounded).weight(.medium))
                    }
                    .frame(minWidth: 170)
                }
                .buttonStyle(.bordered)
                .tint(recording ? Color.ember : nil)
                .accessibilityLabel(recording ? String(localized: "Recording shortcut. Press the key combination, or Escape to cancel.")
                                              : String(localized: "Shortcut: \(shortcut?.localizedDisplay ?? "—"). Activate to record."))

                if !recording && shortcut != nil {
                    Button { shortcut = nil } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Clear shortcut")
                }
            }
            if let warning = shortcut?.localizedWarning {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(Palette.amber)
            }
        }
        .onDisappear { stop() }
    }

    private func toggle() { recording ? stop() : start() }

    private func start() {
        recording = true
        let binding = $shortcut
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let hasModifier = !flags.intersection([.command, .shift, .option, .control]).isEmpty
            if event.keyCode == 53 && !hasModifier {   // plain Esc: cancel, keep the old shortcut
                stop()
                return nil
            }
            // Name the key as the current layout prints it (Ö on Swedish, Z/Y swapped on German).
            var name = KeyboardLayout.name(for: event.keyCode)
            if name.hasPrefix("Key "), let chars = event.charactersIgnoringModifiers, !chars.isEmpty {
                name = chars.uppercased()
            }
            binding.wrappedValue = KeyShortcut(keyCode: event.keyCode,
                                               command: flags.contains(.command),
                                               shift: flags.contains(.shift),
                                               option: flags.contains(.option),
                                               control: flags.contains(.control),
                                               function: KeyboardLayout.isDeliberateFunction(flags, keyCode: event.keyCode),
                                               keyName: name)
            stop()
            return nil
        }
    }

    private func stop() {
        if recording { recording = false }
        if let m = monitor {
            NSEvent.removeMonitor(m)
            monitor = nil
        }
    }
}

/// Editor for one action (default or per-app): what it does + whether it blocks the original.
/// The action picker and its value sit on one row.
struct ActionEditor: View {
    @Binding var action: ButtonAction
    let systemButtonNumber: Int?
    /// Show the kinds of action as a row of tiles (the main action) instead of a menu (per app).
    var tiles = false
    @ObservedObject private var state = AppState.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if tiles { kindTiles }
            HStack(alignment: .top, spacing: 12) {
                if !tiles {
                    Picker("Action", selection: $action.kind) {
                        ForEach(ActionKind.allCases, id: \.self) { k in
                            Label(k.localizedTitle, systemImage: icon(k)).tag(k)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                }

                switch action.kind {
                case .shortcut:
                    ShortcutRecorder(shortcut: $action.shortcut)
                case .mediaKey:
                    Picker("Key", selection: Binding(get: { action.mediaKey ?? .playPause },
                                                     set: { action.mediaKey = $0 })) {
                        ForEach(MediaKey.allCases, id: \.self) { k in Text(verbatim: "\(k.symbol)  \(k.localizedTitle)").tag(k) }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                    .onAppear { if action.mediaKey == nil { action.mediaKey = .playPause } }
                case .openApp:
                    AppPickerRow(bundleID: $action.appBundleID, name: $action.appName)
                case .typeText, .nothing:
                    EmptyView()
                }
                Spacer(minLength: 0)
            }

            if action.kind == .typeText {
                VStack(alignment: .leading, spacing: 4) {
                    TextField("Text to type", text: Binding(get: { action.text ?? "" }, set: { action.text = $0 }),
                              axis: .vertical)
                        .lineLimit(2...6)
                        .textFieldStyle(.roundedBorder)
                    Text("\((action.text ?? "").count.formatted())/\(ButtonAction.maxTextLength.formatted()) characters · typed into the app in front")
                        .font(.caption).foregroundStyle(.secondary)
                    Label("Don't store passwords here: the text is saved unencrypted, and it's never typed into password fields.",
                          systemImage: "lock.slash")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            if systemButtonNumber != nil {
                Toggle("Block the button's normal action", isOn: $action.blockOriginal)
            }
            if let note = blockNote {
                Label(note, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var kindTiles: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
            ForEach(ActionKind.allCases, id: \.self) { k in
                let on = action.kind == k
                Button { action.kind = k } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Image(systemName: icon(k)).font(.system(size: 15)).foregroundStyle(Color.ember)
                        Text(k.localizedTitle).font(.callout.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(on ? Color.ember.opacity(0.08) : Palette.card))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(on ? Color.ember : Palette.stone.opacity(0.22), lineWidth: on ? 2 : 0.5))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(k.localizedTitle)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private func icon(_ k: ActionKind) -> String {
        switch k {
        case .shortcut: return "keyboard"
        case .mediaKey: return "playpause"
        case .openApp: return "app.badge"
        case .typeText: return "text.cursor"
        case .nothing: return "nosign"
        }
    }

    private var blockNote: String? {
        guard action.blockOriginal, let n = systemButtonNumber else { return nil }
        if n <= 1 && !state.config.settings.allowPrimaryButtonSuppression {
            return String(localized: "Blocking \(LocalizedButtonName.systemButton(n)) is off for safety. Allow it in Settings if you really need it.")
        }
        return String(localized: "\(LocalizedButtonName.systemButton(n)) is blocked on all mice while this is active.")
    }
}

/// Picks an app to open: running apps or any app from /Applications.
struct AppPickerRow: View {
    @Binding var bundleID: String?
    @Binding var name: String?

    var body: some View {
        HStack(spacing: 8) {
            if let id = bundleID {
                Image(nsImage: AppIcons.appIcon(bundleID: id)).resizable().frame(width: 22, height: 22)
                Text(name ?? id)
            } else {
                Text("No app chosen").foregroundStyle(.secondary)
            }
            Menu(bundleID == nil ? String(localized: "Choose App") : String(localized: "Change")) {
                ForEach(runningRegularApps(), id: \.processIdentifier) { app in
                    Button(app.localizedName ?? app.bundleIdentifier ?? String(localized: "App")) {
                        bundleID = app.bundleIdentifier
                        name = app.localizedName
                    }
                }
                Divider()
                Button("Choose from Applications…") {
                    if let picked = chooseApplication() {
                        bundleID = picked.0
                        name = picked.1
                    }
                }
            }
            .fixedSize()
        }
    }
}
