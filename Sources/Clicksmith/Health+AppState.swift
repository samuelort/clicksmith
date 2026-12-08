import SwiftUI
import ClicksmithCore

/// UI wording for the Core health model (2.0).
extension AppState {
    var inputMonitoringGranted: Bool { status?.inputMonitoring == "granted" }
    var accessibilityGranted: Bool { status?.accessibility == true }

    var missingPermissions: Int {
        guard engineRunning else { return 0 }
        return (inputMonitoringGranted ? 0 : 1) + (accessibilityGranted ? 0 : 1)
    }

    var health: HealthState {
        HealthModel.evaluate(engineRunning: engineRunning,
                             inputMonitoringGranted: inputMonitoringGranted,
                             accessibilityGranted: accessibilityGranted,
                             emergencyPaused: status?.emergencyPaused == true,
                             paused: config.settings.paused,
                             connectedMice: connectedMice.count)
    }

    var healthVisual: EngineVisualState {
        switch health {
        case .ready: return .active
        case .paused, .needsSetup, .noMouse: return .paused
        case .stopped: return .stopped
        }
    }

    var healthTitle: String {
        switch health {
        case .ready: return String(localized: "Active")
        case .paused(let emergency): return emergency ? String(localized: "Emergency pause") : String(localized: "Paused")
        case .needsSetup: return String(localized: "Setup needed")
        case .noMouse: return String(localized: "No mouse")
        case .stopped: return config.settings.engineEnabled ? String(localized: "Engine stopped") : String(localized: "Engine off")
        }
    }

    var healthDetail: String {
        switch health {
        case .ready:
            let n = config.mappings.filter(\.enabled).count
            return n == 1 ? String(localized: "1 button active") : String(localized: "\(n.formatted()) buttons active")
        case .paused(let emergency):
            return emergency ? String(localized: "Press Resume to continue") : String(localized: "Mappings are paused")
        case .needsSetup(let missing):
            return missing == 1 ? String(localized: "1 permission missing")
                                : String(localized: "\(missing.formatted()) permissions missing")
        case .noMouse: return String(localized: "Connect a mouse to start")
        case .stopped: return String(localized: "Start the engine to use your buttons")
        }
    }
}
