import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ClicksmithCore

// The Settings window (⌘,) is built in SettingsWindowController: one toolbar tab per page below.

// MARK: - General

struct GeneralSettingsView: View {
    @ObservedObject private var state = AppState.shared
    @ObservedObject private var updates = Updates.shared
    @Local private var menuBarAtLogin = false
    @Local private var message: String? = nil
    @Local private var confirmPrimary = false
    @Local private var confirmReset = false
    @Local private var legacyInstalled = false

    private var s: EngineSettings { state.config.settings }

    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Start Clicksmith Engine at login", isOn: Binding(
                    get: { s.launchEngineAtLogin },
                    set: { on in
                        state.update { $0.settings.launchEngineAtLogin = on }
                        guard s.engineEnabled else { return }
                        state.engine.perform({ state.engine.install(atLogin: on) }) { message = $0; state.refreshStatus() }
                    }))
                Toggle("Open Clicksmith in the menu bar at login", isOn: Binding(
                    get: { menuBarAtLogin },
                    set: { on in
                        message = MenuBarLoginItem.set(on)
                        menuBarAtLogin = MenuBarLoginItem.isEnabled
                    }))
                Toggle("Clicksmith Engine enabled", isOn: Binding(
                    get: { s.engineEnabled },
                    set: { on in
                        state.update { $0.settings.engineEnabled = on }
                        let atLogin = s.launchEngineAtLogin
                        state.engine.perform({ on ? state.engine.install(atLogin: atLogin) : state.engine.uninstall() }) {
                            message = $0
                            state.refreshStatus()
                        }
                    }))
                Text("The engine keeps your buttons working even when this window and the menu bar icon are closed.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Behaviour") {
                Toggle("Pause all mappings", isOn: Binding(get: { s.paused }, set: { state.setPaused($0) }))
                Stepper(value: Binding(get: { s.duplicateGuardMs }, set: { v in state.update { $0.settings.duplicateGuardMs = v } }),
                        in: 0...1000, step: 50) {
                    LabeledContent("Ignore repeat presses within", value: "\(s.duplicateGuardMs) ms")
                }
                Stepper(value: Binding(get: { s.wakeRestartDelay }, set: { v in state.update { $0.settings.wakeRestartDelay = v } }),
                        in: 1...10, step: 0.5) {
                    LabeledContent("Wake recovery delay", value: String(format: "%.1f s", s.wakeRestartDelay))
                }
            }

            Section {
                Stepper(value: Binding(get: { s.doublePressMs }, set: { v in state.update { $0.settings.doublePressMs = v } }),
                        in: 150...800, step: 50) {
                    LabeledContent("Double press within", value: "\(s.doublePressMs) ms")
                }
                Stepper(value: Binding(get: { s.holdMs }, set: { v in state.update { $0.settings.holdMs = v } }),
                        in: 200...1500, step: 50) {
                    LabeledContent("Hold for", value: "\(s.holdMs) ms")
                }
            } header: {
                Text("Press styles")
            } footer: {
                Text("A shorter double-press time makes single presses react sooner. The hold time is when a long press fires and the action ring opens.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle("Warn when a mouse battery is low", isOn: Binding(
                    get: { s.lowBatteryWarning }, set: { v in state.update { $0.settings.lowBatteryWarning = v } }))
                Stepper(value: Binding(get: { s.lowBatteryPercent }, set: { v in state.update { $0.settings.lowBatteryPercent = v } }),
                        in: 5...50, step: 5) {
                    LabeledContent("Warn at", value: s.lowBatteryPercent.formatted(.percent))
                }
                .disabled(!s.lowBatteryWarning)
            } header: {
                Text("Battery")
            } footer: {
                Text("Shown for wireless mice whose level macOS knows, usually over Bluetooth. One notification when the level drops, then not again until the mouse has been charged.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle("Emergency pause shortcut ⌃⌥⌘⎋", isOn: Binding(
                    get: { s.emergencyHotKeyEffective },
                    set: { v in state.update { $0.settings.emergencyHotKeyEnabled = v } }))
                    .disabled(s.allowPrimaryButtonSuppression)
                Toggle("Allow blocking left and right click", isOn: Binding(
                    get: { s.allowPrimaryButtonSuppression },
                    set: { v in if v { confirmPrimary = true } else { state.update { $0.settings.allowPrimaryButtonSuppression = false } } }))
            } header: {
                Text("Safety")
            } footer: {
                Text(s.allowPrimaryButtonSuppression
                     ? String(localized: "The emergency shortcut stays on while click blocking is allowed, so you can't lock yourself out.")
                     : String(localized: "⌃⌥⌘⎋ pauses every mapping and button block instantly."))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Appearance") {
                Toggle("Show icon in menu bar", isOn: Binding(
                    get: { s.showMenuBarIcon },
                    set: { v in state.update { $0.settings.showMenuBarIcon = v; if !v { $0.settings.showDockIcon = true } } }))
                Toggle("Show icon in Dock", isOn: Binding(
                    get: { s.showDockIcon },
                    set: { v in state.update { $0.settings.showDockIcon = v; if !v { $0.settings.showMenuBarIcon = true } } }))
                Toggle("Show built-in trackpad and keyboard", isOn: Binding(
                    get: { s.showBuiltInDevices },
                    set: { v in state.update { $0.settings.showBuiltInDevices = v } }))
                Text("At least one icon stays visible so you can always reach Clicksmith.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            if updates.isAvailable {
                Section {
                    Toggle("Check for updates automatically", isOn: Binding(
                        get: { updates.automaticallyChecks }, set: { updates.automaticallyChecks = $0 }))
                    Toggle("Download and install updates automatically", isOn: Binding(
                        get: { updates.automaticallyInstalls }, set: { updates.automaticallyInstalls = $0 }))
                        .disabled(!updates.automaticallyChecks)
                    Toggle("Include beta versions", isOn: Binding(
                        get: { updates.includeBetas }, set: { updates.includeBetas = $0 }))
                    HStack {
                        Button("Check for Updates…") { updates.checkForUpdates(nil) }
                        Spacer()
                        Text(updates.lastCheck.map { String(localized: "Last checked \($0.formatted(.relative(presentation: .named)))") }
                             ?? String(localized: "Not checked yet"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Updates")
                } footer: {
                    Text("Updates come from Clicksmith's GitHub releases and are checked against the project's signing key before they install. Your mappings are kept and the engine restarts by itself. Nothing about you or your Mac is sent.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section("Configuration") {
                HStack {
                    Button("Export…") { exportConfig() }
                    Button("Import…") { importConfig() }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([ClicksmithPaths.config]) }
                    Spacer()
                    Button("Reset All Mappings…", role: .destructive) { confirmReset = true }
                }
            }

            if legacyInstalled || LegacyMigration.canRestore {
                Section("rival3-dpi") {
                    if legacyInstalled {
                        Text("The stand-alone rival3-dpi engine is still installed. Running both makes the DPI button fire twice.")
                        Button("Import DPI → ⇧⌘3 and switch off rival3-dpi") { migrateLegacy() }
                    } else {
                        Text("rival3-dpi is switched off and backed up.")
                        Button("Restore rival3-dpi") {
                            message = LegacyMigration.restore(using: state.engine)
                            legacyInstalled = LegacyMigration.isLegacyInstalled
                        }
                    }
                }
            }

            if let message {
                Section { Label(loc(message), systemImage: "exclamationmark.triangle").foregroundStyle(Palette.amber) }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            // Read system state once when the tab opens, never during rendering.
            menuBarAtLogin = MenuBarLoginItem.isEnabled
            legacyInstalled = LegacyMigration.isLegacyInstalled
        }
        .alert("Allow blocking left and right click?", isPresented: $confirmPrimary) {
            Button("Cancel", role: .cancel) {}
            Button("Allow", role: .destructive) { state.update { $0.settings.allowPrimaryButtonSuppression = true } }
        } message: {
            Text("A wrong mapping could leave you without a working click. ⌃⌥⌘⎋ always pauses Clicksmith and stays on while this is allowed. Quitting the engine also restores normal clicks.")
        }
        .alert("Delete all mappings?", isPresented: $confirmReset) {
            Button("Cancel", role: .cancel) {}
            Button("Delete All", role: .destructive) { state.update { $0.mappings = [] } }
        } message: {
            Text("Settings are kept. Export first if you might want them back.")
        }
    }

    private func exportConfig() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Clicksmith-config.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try state.exportConfig(to: url) } catch { message = error.localizedDescription }
    }

    private func importConfig() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try state.importConfig(from: url); message = nil } catch { message = "\(error)" }
    }

    private func migrateLegacy() {
        let engine = state.engine
        engine.perform({
            let mapping = LegacyMigration.migrate(using: engine)
            DispatchQueue.main.async {
                if AppState.shared.mapping(for: mapping.device, button: mapping.button) == nil { AppState.shared.upsert(mapping) }
            }
            return nil
        }) { msg in
            message = msg
            legacyInstalled = LegacyMigration.isLegacyInstalled
        }
    }
}

// MARK: - Permissions

struct PermissionsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                Text("Only Clicksmith Engine needs these permissions. The settings app needs none. Clicksmith notices changes by itself and restarts the engine when needed.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                PermissionChecklist(detailed: true)
                PermissionTroubleshooting()
            }
            .padding(Space.xl)
        }
    }
}

// MARK: - Diagnostics

struct DiagnosticsView: View {
    @ObservedObject private var state = AppState.shared
    @Local private var mouseReportCopied = false

    private var architecture: String {
        #if arch(arm64)
        return "Apple Silicon"
        #else
        return "Intel"
        #endif
    }

    var body: some View {
        Form {
            Section("Versions") {
                LabeledContent("Clicksmith", value: ClicksmithInfo.displayVersion)
                LabeledContent("Engine", value: (state.status?.engineVersion ?? "—") + (state.engineVersionMismatch != nil ? String(localized: " (restart to update)") : ""))
                LabeledContent("macOS", value: ProcessInfo.processInfo.operatingSystemVersionString)
                LabeledContent("Architecture", value: architecture)
            }
            Section("Engine") {
                LabeledContent("State", value: state.healthTitle)
                LabeledContent("Process ID", value: state.status.map { "\($0.pid)" } ?? "—")
                LabeledContent("Started", value: relative(state.status?.startedAt))
                LabeledContent("Started by wake recovery", value: yesNo(state.status?.startedAfterWake == true))
                LabeledContent("Last sleep", value: relative(state.status?.lastSleep))
                LabeledContent("Last wake", value: relative(state.status?.lastWake))
                LabeledContent("Last fresh-process recovery", value: relative(state.status?.lastWakeRecovery))
                LabeledContent("Last HID start", value: relative(state.status?.lastHIDStart))
                LabeledContent("Last device enumeration", value: relative(state.status?.lastEnumeration))
                LabeledContent("Button blocking active", value: yesNo(state.status?.suppressionActive == true))
                LabeledContent("Last error", value: state.status?.lastError.map(loc) ?? String(localized: "None"))
            }
            Section("Permissions") {
                LabeledContent("Input Monitoring", value: state.status == nil ? "—" : granted(state.inputMonitoringGranted))
                LabeledContent("Accessibility", value: state.status == nil ? "—" : granted(state.accessibilityGranted))
            }
            Section("Devices & mappings") {
                ForEach(state.connectedDevices) { d in
                    LabeledContent(d.name, value: "\(d.key.shortID) · \(transportName(d.transport)) · " + ((d.listening ?? false) ? String(localized: "read") : String(localized: "idle"))
                                   + (state.battery(for: d).map { " · " + $0.formatted(.percent) } ?? ""))
                }
                LabeledContent("HID interfaces read", value: state.status?.listeningDevices.map { "\($0)" } ?? "—")
                LabeledContent("Active mappings", value: "\(state.status?.activeMappings ?? 0)")
                LabeledContent("Profile in effect", value: state.status?.activeProfile ?? "—")
            }
            Section {
                Toggle("Diagnostic mode (15 minutes)", isOn: Binding(
                    get: { state.config.settings.diagnosticModeActive },
                    set: { on in state.update { $0.settings.diagnosticModeUntil = on ? Date().addingTimeInterval(900) : nil } }
                ))
                if state.config.settings.diagnosticModeActive {
                    LabeledContent("Ends", value: relative(state.config.settings.diagnosticModeUntil))
                    LabeledContent("Processing time (avg / max)", value: latencyText)
                }
            } header: {
                Text("Latency")
            } footer: {
                Text("Measures Clicksmith's own time from HID report to posted action. Bluetooth/USB transport is not included. Only timings are recorded — never which buttons or keys.")
            }
            Section {
                HStack {
                    Button("Restart Engine") {
                        state.engine.perform({ state.engine.restart() }) { state.engineMessage = $0; state.refreshStatus() }
                    }
                    Button("Engine Log") { NSWorkspace.shared.open(ClicksmithPaths.logFile) }
                    Button("App Log") { NSWorkspace.shared.open(AppLog.url) }
                    Button("Export Report…") { exportReport() }
                }
            }
            Section {
                HStack {
                    Button("Copy Mouse Report") {
                        state.bluetoothBattery.refresh()
                        let text = MouseRegistry.report(for: state.connectedMice, extra: [""] + state.bluetoothBattery.reportLines)
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                        mouseReportCopied = true
                    }
                    if mouseReportCopied {
                        Label("Copied", systemImage: "checkmark.circle.fill").foregroundStyle(Palette.sage)
                    }
                }
            } header: {
                Text("Mouse hardware")
            } footer: {
                Text("Describes what your mice declare to macOS and over Bluetooth (report sizes, battery, raw descriptor, services), read without sending them anything. Helps add support for battery and lighting. Contains no button presses.")
            }
        }
        .formStyle(.grouped)
    }

    private func yesNo(_ value: Bool) -> String { value ? String(localized: "Yes") : String(localized: "No") }
    private func granted(_ value: Bool) -> String { value ? String(localized: "Granted") : String(localized: "Not granted") }

    private var latencyText: String {
        guard let avg = state.status?.latencyAvgMicros, let max = state.status?.latencyMaxMicros else { return String(localized: "Press a mapped button") }
        return String(format: "%.1f µs / %.1f µs", avg, max)
    }

    private struct Report: Encodable {
        let generated: Date
        let appVersion: String
        let macOS: String
        let architecture: String
        let engineInstalled: Bool
        let engineRunning: Bool
        let status: EngineStatus?
        let settings: EngineSettings
        let mappingCount: Int
        let overrideCount: Int
    }

    private func exportReport() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Clicksmith-diagnostics.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let report = Report(generated: Date(), appVersion: ClicksmithInfo.version,
                            macOS: ProcessInfo.processInfo.operatingSystemVersionString, architecture: architecture,
                            engineInstalled: state.engineInstalled, engineRunning: state.engineRunning,
                            status: state.status, settings: state.config.settings,
                            mappingCount: state.config.mappings.count,
                            overrideCount: state.config.mappings.reduce(0) { $0 + $1.overrides.count })
        if let data = try? ConfigCodec.encoder().encode(report) { try? data.write(to: url) }
    }
}

// MARK: - About

struct AboutView: View {
    var body: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 10)
            LogoImage(size: 128)
                .shadow(color: Palette.copper.opacity(0.35), radius: 18, y: 8)
            Text("Clicksmith").font(.largeTitle.weight(.semibold))
            Text("Version \(ClicksmithInfo.displayVersion)").foregroundStyle(.secondary)
            Text("Small clicks. A calmer workflow.").font(.title3)
            Label("Local only · no telemetry · no keystroke logging", systemImage: "hand.raised.fill")
                .font(.callout.weight(.medium))
                .foregroundStyle(Palette.sage)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(Palette.sage.opacity(0.12)))
                .padding(.top, Space.xs)
            Text("Native IOHID input with fresh-process wake recovery.\nMIT License.")
                .multilineTextAlignment(.center)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(30)
    }
}
