import SwiftUI
import AppKit
import ClicksmithCore

// MARK: - Shell

/// Standard Mac sidebar window: system sidebar material (Liquid Glass on macOS 26),
/// collapsible sidebar, ⌘1–⌘3 from the View menu. Settings live in their own window.
struct MainView: View {
    @ObservedObject private var state = AppState.shared

    var body: some View {
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Palette.canvas)
        }
        .navigationSplitViewStyle(.balanced)
    }

    @ViewBuilder private var detail: some View {
        switch state.selection {
        case .overview: OverviewView()
        case .buttons: ButtonsView()
        case .apps: AppsView()
        }
    }
}

private struct Sidebar: View {
    @ObservedObject private var state = AppState.shared

    private var selection: Binding<SidebarItem?> {
        Binding(get: { state.selection }, set: { if let item = $0 { state.selection = item } })
    }

    var body: some View {
        List(selection: selection) {
            ForEach(SidebarItem.allCases) { item in
                Label(item.title, systemImage: item.icon)
                    .badge(item == .overview ? state.missingPermissions : 0)
                    .tag(item)
            }
            if !state.visibleDevices.isEmpty || state.hiddenBuiltInCount > 0 {
                Section("Mice") {
                    ForEach(state.visibleDevices) { d in
                        Button {
                            state.selectedDeviceID = d.id
                            state.selection = .buttons
                        } label: {
                            HStack(spacing: 6) {
                                Label(d.name, systemImage: d.isBuiltIn ? "laptopcomputer" : "computermouse")
                                    .lineLimit(1)
                                    .opacity(d.connected ? 1 : 0.55)
                                Spacer(minLength: 0)
                                if let b = state.battery(for: d) {
                                    BatteryBadge(percent: b, threshold: state.config.settings.lowBatteryPercent)
                                } else if d.connected {
                                    StatusDot(state: .active)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(d.connected ? transportName(d.transport) : String(localized: "Not connected"))
                        .accessibilityLabel(d.connected ? d.name : String(localized: "\(d.name) (not connected)"))
                    }
                    if state.hiddenBuiltInCount > 0 {
                        Button(state.hiddenBuiltInCount == 1 ? String(localized: "1 built-in device hidden · Show")
                               : String(localized: "\(state.hiddenBuiltInCount.formatted()) built-in devices hidden · Show")) {
                            state.update { $0.settings.showBuiltInDevices = true }
                        }
                        .buttonStyle(.accentLink)
                        .font(.caption)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button { state.openSettings(state.missingPermissions > 0 ? .permissions : .general) } label: {
                StatusPill(state: state.healthVisual, text: state.healthTitle)
            }
            .buttonStyle(.plain)
            .help("\(state.healthDetail). Click to open Settings.")
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Space.l)
            .padding(.vertical, Space.m)
        }
    }
}

// MARK: - Overview

struct OverviewView: View {
    @ObservedObject private var state = AppState.shared
    @Local private var showNewMapping = false
    @Local private var editing: ButtonMapping? = nil

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                hero
                if state.missingPermissions > 0 { setupCard }
                banners
                // Cards in the row share their height.
                HStack(alignment: .top, spacing: Space.l) {
                    buttonsCard
                    profilesCard
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .pageFrame()
        }
        .sheet(isPresented: $showNewMapping) { NewMappingSheet().tint(Color.ember) }
        .sheet(item: $editing) { (m: ButtonMapping) in MappingEditor(mapping: m, isNew: false).tint(Color.ember) }
    }

    // MARK: Status

    /// The one question that matters first: is it working? The user's mouse is drawn with
    /// the mapped buttons in copper; engine facts sit underneath.
    private var hero: some View {
        HStack(alignment: .center, spacing: Space.xl) {
            MouseDiagram(hotspots: [.left, .right, .middle, .special("DPI Button"), .forward, .back],
                         pending: nil, hovered: .constant(nil),
                         mapped: { overviewMapped($0) }, help: { _ in "" }, onTap: { _ in })
                .scaleEffect(0.6)
                .frame(width: 120, height: 176)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center) {
                    StatusPill(state: state.healthVisual, text: state.healthTitle)
                        .help(state.healthDetail)
                    Spacer()
                    Toggle("Pause all", isOn: Binding(get: { state.config.settings.paused }, set: { state.setPaused($0) }))
                        .toggleStyle(.switch)
                        .help("Pause every mapping. ⌃⌥⌘⎋ is the emergency pause.")
                }
                Text(heroTitle).font(.title2.weight(.semibold)).padding(.top, 2)
                Text(heroSubtitle).foregroundStyle(.secondary).lineLimit(2)
                if state.engineRunning {
                    TimelineView(.periodic(from: .now, by: 30)) { _ in
                        HStack(alignment: .top, spacing: Space.xl) {
                            metric(duration(since: state.status?.startedAt), label: "Uptime")
                            metric(activeProfileName, label: "Active profile")
                            metric(state.status?.lastWakeRecovery == nil ? String(localized: "Ready") : String(localized: "Recovered"),
                                   label: "After sleep")
                        }
                    }
                    .padding(.top, Space.s)
                }
                HStack(spacing: Space.m) {
                    if state.engineRunning {
                        Button("Restart Engine") { restartEngine() }
                    } else {
                        Button("Start Engine") { startEngine() }.prominentButtonStyle()
                    }
                    Button("Diagnostics") { state.openSettings(.diagnostics) }.buttonStyle(.accentLink)
                }
                .padding(.top, Space.s)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .heroBackground()
    }

    private var heroTitle: String {
        if !state.engineRunning {
            return state.config.settings.engineEnabled ? String(localized: "The engine isn't running.")
                                                       : String(localized: "The engine is switched off.")
        }
        switch state.config.mappings.filter(\.enabled).count {
        case 0: return String(localized: "No buttons mapped yet.")
        case 1: return String(localized: "1 button mapped")
        case let n: return String(localized: "\(n.formatted()) buttons mapped")
        }
    }

    private var heroSubtitle: String {
        let mice = state.connectedMice
        if !state.engineRunning || mice.isEmpty { return engineCaption }
        if mice.count == 1, let d = mice.first {
            let t = transportName(d.transport)
            let name = state.nameWithBattery(d)
            return t.isEmpty ? name : "\(name) · \(t)"
        }
        return mice.map(state.nameWithBattery).joined(separator: " · ")
    }

    private var activeProfileName: String {
        if let last = state.lastUsedApp, last.profile != nil { return last.name }
        return String(localized: "Default")
    }

    /// Whether any enabled mapping uses this part of the drawing (any mouse).
    private func overviewMapped(_ h: MouseHotspot) -> Bool {
        let active = state.config.mappings.filter(\.enabled)
        if let n = h.systemNumber {
            return active.contains { $0.systemButtonNumber == n || ($0.systemButtonNumber == nil && SystemButton.guessNumber(for: $0.button) == n) }
        }
        return active.contains { $0.systemButtonNumber == nil && SystemButton.guessNumber(for: $0.button) == nil }
    }

    // MARK: Setup

    private var setupCard: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.s) {
                Image(systemName: "checklist").foregroundStyle(Palette.amber).accessibilityHidden(true)
                Text("Finish setup").font(.headline)
            }
            Text("Switch on “Clicksmith Engine” in both lists. Clicksmith notices when you come back and restarts the engine for you.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            PermissionChecklist()
            PermissionTroubleshooting()
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.amber.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.amber.opacity(0.22)))
    }

    // MARK: Cards

    private var canMap: Bool { state.engineRunning && state.inputMonitoringGranted }

    private var buttonsCard: some View {
        Card(title: "Your buttons", systemImage: "computermouse") {
            if state.config.mappings.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No buttons mapped yet.").font(.title3.weight(.semibold))
                    Text("Map a mouse button to a shortcut, media key, app or text snippet.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                VStack(spacing: 0) {
                    ForEach(state.config.mappings) { m in
                        MappingRow(mapping: m, showDevice: false) { editing = m }
                        if m.id != state.config.mappings.last?.id { Divider().padding(.leading, 28) }
                    }
                }
            }
            Spacer(minLength: 0)
            HStack {
                Button { showNewMapping = true } label: { Label("New Mapping", systemImage: "plus") }
                    .prominentButtonStyle()
                    .disabled(!canMap)
                    .help(canMap ? String(localized: "Map another mouse button") : String(localized: "Finish setup first"))
                Spacer()
                if !state.config.mappings.isEmpty {
                    Button("Open Buttons") { state.selection = .buttons }.buttonStyle(.accentLink)
                }
            }
            .padding(.top, Space.xs)
        }
    }

    private var profilesCard: some View {
        Card(title: "Profiles", systemImage: "square.stack.3d.up") {
            VStack(alignment: .leading, spacing: Space.m) {
                profileRow(icon: Image(systemName: "globe"), isSymbol: true,
                           name: String(localized: "Default"), detail: String(localized: "All other apps"),
                           active: state.lastUsedApp != nil && state.lastUsedApp?.profile == nil)
                ForEach(state.appProfiles) { p in
                    profileRow(icon: Image(nsImage: AppIcons.appIcon(bundleID: p.id)), isSymbol: false, name: p.name,
                               detail: p.overrideCount == 1 ? String(localized: "1 button changed")
                                   : String(localized: "\(p.overrideCount.formatted()) buttons changed"),
                               active: state.lastUsedApp?.bundleID == p.id)
                }
            }
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline) {
                Button(state.appProfiles.isEmpty ? String(localized: "Set up an app") : String(localized: "Manage apps")) { state.selection = .apps }
                    .buttonStyle(.accentLink)
                Spacer()
                if let last = state.lastUsedApp {
                    Text("Last active: \(last.name)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    private func profileRow(icon: Image, isSymbol: Bool, name: String, detail: String, active: Bool) -> some View {
        HStack(spacing: Space.m) {
            icon.resizable().interpolation(.high).scaledToFit()
                .padding(isSymbol ? 2 : 0)
                .frame(width: 22, height: 22)
                .foregroundStyle(Palette.stone)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.body.weight(.medium))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if active {
                Text("In use").font(.caption2.weight(.semibold))
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(Palette.copper.opacity(0.13)))
                    .foregroundStyle(Palette.copper)
            }
        }
    }

    private var engineCaption: String {
        if !state.inputMonitoringGranted { return String(localized: "Waiting for Input Monitoring permission") }
        let names = state.listeningNames
        if names.isEmpty { return String(localized: "Waiting for a mouse") }
        return names.joined(separator: " · ")
    }

    private func metric(_ value: String, label: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.callout.weight(.semibold)).monospacedDigit()
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }

    // MARK: Banners & actions

    @ViewBuilder private var banners: some View {
        if state.status?.emergencyPaused == true {
            Banner(kind: .warning, text: "Emergency pause is on (⌃⌥⌘⎋). Mappings and button blocking are off.",
                   actionTitle: "Resume") { state.resumeFromEmergency() }
        }
        if let v = state.engineVersionMismatch {
            Banner(kind: .info, text: "The engine is still version \(v). Restart it to use Clicksmith \(ClicksmithInfo.displayVersion).",
                   actionTitle: "Restart") { restartEngine() }
        }
        if let e = state.configLoadError { Banner(kind: .error, verbatim: e) }
        if let e = state.saveError { Banner(kind: .error, verbatim: e) }
        // Permission problems are shown once, in the setup card above.
        if state.missingPermissions == 0, let e = state.status?.lastError {
            Banner(kind: .warning, verbatim: e, actionTitle: "Diagnostics") { state.openSettings(.diagnostics) }
        }
        if let m = state.engineMessage { Banner(kind: .error, verbatim: loc(m)) }
    }

    private func restartEngine() {
        state.engine.perform({ state.engine.restart() }) { state.engineMessage = $0; state.refreshStatus() }
    }

    private func startEngine() {
        let atLogin = state.config.settings.launchEngineAtLogin
        state.update { $0.settings.engineEnabled = true }
        state.engine.perform({ state.engine.install(atLogin: atLogin) }) { state.engineMessage = $0; state.refreshStatus() }
    }
}
