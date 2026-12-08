import SwiftUI
import AppKit
import Combine
import ClicksmithCore

/// First-run guide, shown inside the main window. Four steps: welcome (and move to
/// Applications when opened from the disk image), engine, permissions with live checks,
/// and a short "you're ready" page that leads to the first mapping.
struct OnboardingView: View {
    enum Step: Int, CaseIterable { case welcome, engine, permissions, ready }

    @ObservedObject private var state = AppState.shared
    @Local private var step = Step.welcome
    @Local private var launchAtLogin = true
    @Local private var legacyInstalled = LegacyMigration.isLegacyInstalled
    @Local private var importLegacy = true
    @Local private var working = false
    @Local private var message: String? = nil
    @Local private var inApplications = AppMover.isInApplicationsFolder

    /// While the permissions step is open, re-read the engine status every second so the
    /// checkmarks turn green as soon as the user flips the switches in System Settings.
    private let poll = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var allGranted: Bool { state.engineRunning && state.inputMonitoringGranted && state.accessibilityGranted }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch step {
                case .welcome: welcome
                case .engine: engineStep
                case .permissions: permissionsStep
                case .ready: readyStep
                }
            }
            .frame(maxWidth: 580, maxHeight: .infinity)
            .padding(32)
            .animation(.easeInOut(duration: 0.2), value: step)

            Divider()
            footer.padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.canvas)
        .onReceive(poll) { _ in
            if step == .permissions { state.refreshStatus() }
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: Space.s) {
            HStack(spacing: 6) {
                ForEach(Step.allCases, id: \.rawValue) { s in
                    Capsule()
                        .fill(s == step ? Color.ember : Color.secondary.opacity(0.25))
                        .frame(width: s == step ? 18 : 7, height: 7)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Step \(step.rawValue + 1) of \(Step.allCases.count)")
            Spacer()
            if step != .welcome && step != .ready {
                Button("Back") { message = nil; step = Step(rawValue: step.rawValue - 1) ?? .welcome }
                    .disabled(working)
            }
            switch step {
            case .welcome:
                if !inApplications {
                    Button("Continue Without Moving") { step = .engine }
                }
                Button(inApplications ? "Get Started" : "Move to Applications") {
                    if inApplications { step = .engine } else { moveToApplications() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(working)
            case .engine:
                if message != nil { Button("Skip for Now") { message = nil; step = .permissions } }
                Button("Start Engine") { startEngine() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(working)
            case .permissions:
                if !allGranted { Button("Finish Later") { step = .ready } }
                Button("Continue") { step = .ready }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!allGranted)
            case .ready:
                Button("Explore Overview") { finish(open: .overview) }
                Button("Map My First Button") { finish(open: .buttons) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    // MARK: - Steps

    private var welcome: some View {
        VStack(spacing: 14) {
            Image(nsImage: AppIcons.logo).resizable().frame(width: 112, height: 112)
                .shadow(color: .black.opacity(0.10), radius: 14, y: 6)
                .accessibilityHidden(true)
            Text("Welcome to Clicksmith").font(.largeTitle.weight(.semibold))
            Text("Give every mouse button a job: a shortcut, a media key, an app or a snippet of text, the same everywhere or different in each app.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: Space.l) {
                promise("lock.shield", "Private", "Nothing leaves this Mac. No network, no telemetry.")
                promise("bolt", "Light", "A tiny engine that ignores the trackpad.")
                promise("arrow.uturn.backward", "Safe", "⌃⌥⌘⎋ pauses everything, any time.")
            }
            .padding(.top, Space.s)
            if !inApplications {
                Banner(kind: .info,
                       text: "Clicksmith is running from the disk image or Downloads. Move it to Applications first so the engine keeps working after you eject the disk image.")
                    .padding(.top, Space.s)
            }
            if let message { Banner(kind: .error, text: message) }
        }
    }

    private func promise(_ icon: String, _ title: String, _ detail: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.title2).foregroundStyle(Color.ember).accessibilityHidden(true)
            Text(title).font(.headline)
            Text(detail).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }

    private var engineStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            stepTitle("Start the engine", "Step 1 of 2")
            Text("Clicksmith Engine is a small background helper that notices your button presses and sends the action you chose. It keeps running when this window is closed and restarts itself cleanly after sleep.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Toggle("Start Clicksmith Engine when I log in", isOn: $launchAtLogin)
            if legacyInstalled {
                Toggle("Import my rival3-dpi setup (DPI → ⇧⌘3) and switch rival3-dpi off", isOn: $importLegacy)
                Text("Recommended, otherwise the DPI button fires twice. rival3-dpi is backed up and can be restored in Settings.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if working { ProgressView("Starting the engine…").controlSize(.small) }
            if let message { Banner(kind: .error, text: message) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var permissionsStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            stepTitle("Allow two permissions", "Step 2 of 2")
            Text("macOS asks before any app can read a mouse or send keystrokes. Click Open, then switch on “Clicksmith Engine”. This window updates by itself.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            permission(1, "Input Monitoring", "So the engine can see which mouse button you press.",
                       state.inputMonitoringGranted, SystemSettingsLink.inputMonitoring)
            permission(2, "Accessibility", "So the engine can send the shortcut or action you assign.",
                       state.accessibilityGranted, SystemSettingsLink.accessibility)
            if allGranted {
                Banner(kind: .info, text: "All set. Clicksmith Engine can read your mouse and send actions.")
            } else if !state.engineRunning {
                Banner(kind: .warning, text: "The engine isn't running yet. It may be restarting after a permission change.",
                       actionTitle: "Restart Engine") { restartEngine() }
            }
            DisclosureGroup("“Clicksmith Engine” isn't in the list") {
                VStack(alignment: .leading, spacing: Space.s) {
                    Text("In System Settings click +, then choose Clicksmith Engine. It lives inside Clicksmith: click Show Engine below and drag it into the list.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Show Engine in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([state.engine.engineAppURL])
                        }
                        Button("Restart Engine") { restartEngine() }
                    }
                }
                .padding(.top, Space.s)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.callout)
            if let message { Banner(kind: .error, text: message) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var readyStep: some View {
        VStack(spacing: 14) {
            Image(systemName: allGranted ? "checkmark.seal.fill" : "clock.badge.exclamationmark")
                .font(.system(size: 52, weight: .regular))
                .foregroundStyle(allGranted ? Palette.sage : Palette.amber)
                .accessibilityHidden(true)
            Text(allGranted ? "You're ready" : "Almost ready").font(.largeTitle.weight(.semibold))
            Text(allGranted ? "Here's how to make the most of Clicksmith."
                            : "Permissions can be finished any time in Settings › Permissions. Until then your buttons work as usual.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: Space.m) {
                tip("computermouse", "Buttons", "Click a button on the mouse drawing, press it once, and choose what it does.")
                tip("square.grid.2x2", "Apps", "Give a button a different job in one app, like mute in Teams.")
                tip("menubar.rectangle", "Menu bar", "Pause, resume and open Clicksmith from the mouse icon at the top of the screen.")
                tip("hand.raised", "Emergency pause", "Press ⌃⌥⌘⎋ to stop every mapping at once.")
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardBackground()
            .padding(.top, Space.s)
        }
    }

    private func stepTitle(_ title: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(caption).font(.subheadline).foregroundStyle(.secondary)
            Text(title).font(.title.weight(.semibold))
        }
    }

    private func tip(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            Image(systemName: icon).foregroundStyle(Color.ember).frame(width: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func permission(_ number: Int, _ title: String, _ detail: String, _ granted: Bool, _ url: URL) -> some View {
        HStack(spacing: Space.m) {
            Image(systemName: granted ? "checkmark.circle.fill" : "\(number).circle")
                .foregroundStyle(granted ? Palette.sage : Palette.amber)
                .font(.title2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(granted ? "Allowed" : detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if !granted { Button("Open") { NSWorkspace.shared.open(url) } }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(granted ? Palette.sage.opacity(0.35) : Palette.stone.opacity(0.15)))
        .accessibilityElement(children: .combine)
        .accessibilityValue(granted ? "Allowed" : "Not allowed yet")
    }

    // MARK: - Actions

    private func moveToApplications() {
        working = true
        message = nil
        AppLog.step("Onboarding: moving app to Applications")
        if let error = AppMover.moveToApplicationsAndRelaunch() {
            working = false
            message = error
            AppLog.step("Onboarding: move failed: \(error)")
        }
    }

    private func startEngine() {
        working = true
        message = nil
        let atLogin = launchAtLogin
        let migrate = importLegacy && legacyInstalled
        let engine = state.engine
        state.update {
            $0.settings.launchEngineAtLogin = atLogin
            $0.settings.engineEnabled = true
        }
        AppLog.step("Onboarding: installing engine (migrate rival3-dpi: \(migrate))")
        engine.perform({
            if migrate {
                let mapping = LegacyMigration.migrate(using: engine)
                DispatchQueue.main.async {
                    if AppState.shared.mapping(for: mapping.device, button: mapping.button) == nil {
                        AppState.shared.upsert(mapping)
                    }
                }
            }
            return engine.install(atLogin: atLogin)
        }) { error in
            working = false
            message = error
            AppState.shared.refreshStatus()
            AppLog.step("Onboarding: engine install \(error == nil ? "OK" : "failed: \(error!)")")
            if error == nil { step = .permissions }
        }
    }

    private func restartEngine() {
        state.engine.perform({ state.engine.restart() }) { message = $0 }
    }

    private func finish(open section: SidebarItem) {
        state.selection = section
        state.update { $0.settings.onboardingCompleted = true }
        AppLog.step("Onboarding completed")
    }
}

/// Moves a copy of Clicksmith opened from the disk image or Downloads into Applications and
/// relaunches it from there, so the engine's launch agent points at a lasting location.
enum AppMover {
    static var isInApplicationsFolder: Bool {
        AppLocationPolicy.isAllowed(path: Bundle.main.bundlePath, home: NSHomeDirectory())
    }

    /// Returns an error message, or nil when the new copy is launching (this one then quits).
    static func moveToApplicationsAndRelaunch() -> String? {
        let fm = FileManager.default
        var folder = URL(fileURLWithPath: "/Applications", isDirectory: true)
        if !fm.isWritableFile(atPath: folder.path) {
            folder = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let destination = folder.appendingPathComponent("Clicksmith.app")
        do {
            if fm.fileExists(atPath: destination.path) {
                try fm.trashItem(at: destination, resultingItemURL: nil)
            }
            try fm.copyItem(at: Bundle.main.bundleURL, to: destination)
        } catch {
            return "Couldn't copy Clicksmith to \(folder.path) (\(error.localizedDescription)). Drag Clicksmith into Applications in Finder instead, then open it from there."
        }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: destination, configuration: config) { _, error in
            DispatchQueue.main.async {
                if let error {
                    AppLog.write("Relaunch from Applications failed: \(error.localizedDescription)")
                } else {
                    NSApp.terminate(nil)
                }
            }
        }
        return nil
    }
}
