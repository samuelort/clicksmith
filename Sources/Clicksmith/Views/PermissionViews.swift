import SwiftUI
import AppKit
import ClicksmithCore

/// The permission checklist used in the first-run guide, on Overview and in Settings.
/// Each row opens its own pane in System Settings and turns green by itself (see PermissionFlow).
struct PermissionChecklist: View {
    @ObservedObject private var state = AppState.shared
    /// Longer explanations, for Settings and the first-run guide.
    var detailed = false

    var body: some View {
        // Only the first permission still missing gets the prominent button: one next step.
        let next = EnginePermission.allCases.first { !$0.isGranted(in: state) }
        VStack(alignment: .leading, spacing: Space.s) {
            ForEach(Array(EnginePermission.allCases.enumerated()), id: \.element) { index, p in
                PermissionRowView(permission: p, number: index + 1, detailed: detailed, isNext: p == next)
            }
        }
    }
}

private struct PermissionRowView: View {
    @ObservedObject private var state = AppState.shared
    let permission: EnginePermission
    let number: Int
    let detailed: Bool
    var isNext = false

    private var granted: Bool { permission.isGranted(in: state) }
    private var unknown: Bool { state.status == nil }

    private var title: LocalizedStringKey {
        switch permission {
        case .inputMonitoring: return "Input Monitoring"
        case .accessibility: return "Accessibility"
        }
    }

    private var detail: LocalizedStringKey {
        switch (permission, detailed) {
        case (.inputMonitoring, false): return "Lets the engine see which mouse button you press."
        case (.inputMonitoring, true): return "Lets the engine see which mouse button you press. Button events are handled on this Mac and never stored or sent anywhere."
        case (.accessibility, false): return "Lets the engine send the action you assign."
        case (.accessibility, true): return "Lets the engine send the action you assign, and block a button's normal action when you ask it to."
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: Space.m) {
            Image(systemName: granted ? "checkmark.circle.fill" : "\(number).circle")
                .font(.title2)
                .foregroundStyle(granted ? Palette.sage : Palette.amber)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Space.m)
            if granted {
                Text("Allowed").font(.callout.weight(.medium)).foregroundStyle(Palette.sage)
            } else if unknown {
                Text("Engine not running").font(.callout).foregroundStyle(.secondary)
            } else {
                if isNext {
                    Button("Open System Settings") { PermissionFlow.shared.open(permission) }
                        .prominentButtonStyle()
                        .help("Opens Privacy & Security at the right list. Switch on “Clicksmith Engine” there.")
                } else {
                    Button("Open System Settings") { PermissionFlow.shared.open(permission) }
                        .help("Opens Privacy & Security at the right list. Switch on “Clicksmith Engine” there.")
                }
            }
        }
        .padding(Space.m)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(granted ? Palette.sage.opacity(0.35) : (isNext && !unknown ? Palette.amber.opacity(0.7) : Palette.stone.opacity(0.15)),
                          lineWidth: isNext && !granted && !unknown ? 1.5 : 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .accessibilityValue(granted ? String(localized: "Allowed") : String(localized: "Not allowed yet"))
    }
}

/// What to do when the engine is missing from the list (mostly after building Clicksmith
/// yourself, when every build gets a new signature). Collapsed by default.
struct PermissionTroubleshooting: View {
    @ObservedObject private var state = AppState.shared

    var body: some View {
        DisclosureGroup("“Clicksmith Engine” isn't in the list") {
            VStack(alignment: .leading, spacing: Space.s) {
                Text("In System Settings click +, then add Clicksmith Engine. It lives inside Clicksmith: click Show Engine in Finder and drag it into the list, or press ⇧⌘G and paste the path. After building Clicksmith yourself, remove the old entry first.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Show Engine in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([state.engine.engineAppURL])
                    }
                    Button("Copy Path") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(state.engine.engineAppURL.path, forType: .string)
                    }
                    Button("Restart Engine") { PermissionFlow.shared.restartEngine() }
                }
            }
            .padding(.top, Space.s)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.callout)
    }
}
