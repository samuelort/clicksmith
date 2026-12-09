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
            .accessibilityLabel("Step \((step.rawValue + 1).formatted()) of \(Step.allCases.count.formatted())")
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
                Button(inApplications ? String(localized: "Get Started") : String(localized: "Move to Applications")) {
                    if inApplications { step = .engine } else { moveToApplications() }
                }
                .prominentButtonStyle()
                .keyboardShortcut(.defaultAction)
                .disabled(working)
            case .engine:
                if message != nil { Button("Skip for Now") { message = nil; step = .permissions } }
                Button("Start Engine") { startEngine() }
                    .prominentButtonStyle()
                    .keyboardShortcut(.defaultAction)
                    .disabled(working)
            case .permissions:
                if !allGranted { Button("Finish Later") { step = .ready } }
                Button("Continue") { step = .ready }
                    .prominentButtonStyle()
                    .keyboardShortcut(.defaultAction)
                    .disabled(!allGranted)
            case .ready:
                Button("Explore Overview") { finish(open: .overview) }
                Button("Map My First Button") { finish(open: .buttons) }
                    .prominentButtonStyle()
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    // MARK: - Steps

    private var welcome: some View {
        VStack(spacing: 14) {
            LogoImage(size: 112)
                .shadow(color: Palette.copper.opacity(0.35), radius: 16, y: 8)
            Text("Welcome to Clicksmith").font(.largeTitle.weight(.semibold))
            Text("Give every mouse button a job: a shortcut, a media key, an app or a snippet of text, the same everywhere or different in each app.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: Space.l) {
                promise("lock.shield", "Private", "Nothing leaves this Mac. No network, no telemetry.")
                promise("bolt", "Light", "A tiny engine that ignores the trackpad.")
                promise("arrow.uturn.backward", "Safe", "⌃⌥⌘⎋ pauses everything, any time.")
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, Space.s)
            if !inApplications {
                Banner(kind: .info,
                       text: "Clicksmith is running from the disk image or Downloads. Move it to Applications first so the engine keeps working after you eject the disk image.")
                    .padding(.top, Space.s)
            }
            if let message { Banner(kind: .error, verbatim: loc(message)) }
        }
    }

    private func promise(_ icon: String, _ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon).font(.title3).foregroundStyle(Color.ember).accessibilityHidden(true)
            Text(title).font(.headline)
            Text(detail).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardBackground()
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
            if let message { Banner(kind: .error, verbatim: loc(message)) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var permissionsStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            stepTitle("Allow two permissions", "Step 2 of 2")
            Text("macOS asks before any app can read a mouse or send keystrokes. Click Open System Settings, switch on “Clicksmith Engine”, then come back. Clicksmith notices by itself.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            PermissionChecklist()
            if allGranted {
                Banner(kind: .info, text: "All set. Clicksmith Engine can read your mouse and send actions.")
            } else if !state.engineRunning {
                Banner(kind: .warning, text: "The engine isn't running yet. It may be restarting after a permission change.",
                       actionTitle: "Restart Engine") { PermissionFlow.shared.restartEngine() }
            }
            PermissionTroubleshooting()
            if let message { Banner(kind: .error, verbatim: loc(message)) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var readyStep: some View {
        VStack(spacing: 14) {
            LogoImage(size: 88)
                .shadow(color: Palette.copper.opacity(0.30), radius: 12, y: 6)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: allGranted ? "checkmark.circle.fill" : "clock.fill")
                        .font(.system(size: 26))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, allGranted ? Palette.sage : Palette.amber)
                        .background(Circle().fill(Palette.canvas).padding(-2))
                        .offset(x: 6, y: 6)
                        .accessibilityHidden(true)
                }
            Text(allGranted ? String(localized: "You're ready") : String(localized: "Almost ready")).font(.largeTitle.weight(.semibold))
            Text(allGranted ? String(localized: "Here's how to make the most of Clicksmith.")
                            : String(localized: "Permissions can be finished any time in Settings › Permissions. Until then your buttons work as usual."))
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

    private func stepTitle(_ title: LocalizedStringKey, _ caption: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(caption).font(.subheadline).foregroundStyle(.secondary)
            Text(title).font(.title.weight(.semibold))
        }
    }

    private func tip(_ icon: String, _ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            Image(systemName: icon).foregroundStyle(Color.ember).frame(width: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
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
            let path = folder.path, reason = error.localizedDescription
            return String(localized: "Couldn't copy Clicksmith to \(path) (\(reason)). Drag Clicksmith into Applications in Finder instead, then open it from there.")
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
