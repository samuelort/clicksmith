import AppKit
import IOKit
import IOKit.hid
import UserNotifications
import ClicksmithCore

// 3.0: what the settings app reads about the mice themselves, straight from the I/O Registry.
// Reading the registry needs no permission and never sends anything to a mouse, so it stays
// out of the engine and the input path.

enum MouseRegistry {
    /// Every HID device in the registry, with a reader for its properties.
    private static func forEachHIDDevice(_ body: (io_service_t) -> Void) {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDDevice"), &iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            body(service)
            IOObjectRelease(service)
        }
    }

    private static func property(_ service: io_service_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    /// The property on the device or any service below it (Bluetooth mice keep their battery
    /// level on a child service).
    private static func search(_ service: io_service_t, _ key: String) -> Any? {
        IORegistryEntrySearchCFProperty(service, kIOServicePlane, key as CFString, kCFAllocatorDefault,
                                        IOOptionBits(kIORegistryIterateRecursively))
    }

    /// Battery levels that macOS knows for HID devices.
    static func batteries() -> [BatteryRecord] {
        var out: [BatteryRecord] = []
        forEachHIDDevice { s in
            guard let vendor = property(s, kIOHIDVendorIDKey) as? Int, let product = property(s, kIOHIDProductIDKey) as? Int,
                  let percent = BatteryMatcher.percent(from: property(s, "BatteryPercent") ?? search(s, "BatteryPercent"))
            else { return }
            let record = BatteryRecord(vendorID: vendor, productID: product,
                                       serial: property(s, kIOHIDSerialNumberKey) as? String, percent: percent)
            if !out.contains(record) { out.append(record) }
        }
        return out
    }

    /// A plain-text description of the connected mice's HID interfaces: what reports they
    /// declare, their sizes and the raw report descriptor. For working out what a mouse
    /// supports (battery, lighting) without sending it anything. Contains no input.
    static func report(for mice: [DeviceInfo], extra: [String] = []) -> String {
        var lines: [String] = ["Clicksmith mouse report", "Version \(ClicksmithInfo.version), \(ProcessInfo.processInfo.operatingSystemVersionString)", ""]
        let keys = mice.map(\.key)
        forEachHIDDevice { s in
            guard let vendor = property(s, kIOHIDVendorIDKey) as? Int, let product = property(s, kIOHIDProductIDKey) as? Int,
                  keys.contains(where: { $0.vendorID == vendor && $0.productID == product }) else { return }
            func text(_ key: String) -> String { property(s, key).map { "\($0)" } ?? "—" }
            lines.append(String(format: "## %@ [%04X:%04X]", text(kIOHIDProductKey), vendor, product))
            lines.append("Transport: \(text(kIOHIDTransportKey))  Manufacturer: \(text(kIOHIDManufacturerKey))")
            lines.append("Primary usage: page \(text(kIOHIDPrimaryUsagePageKey)) usage \(text(kIOHIDPrimaryUsageKey))")
            lines.append("Usage pairs: \(compact(property(s, kIOHIDDeviceUsagePairsKey)))")
            lines.append("Report sizes: input \(text(kIOHIDMaxInputReportSizeKey)), output \(text(kIOHIDMaxOutputReportSizeKey)), feature \(text(kIOHIDMaxFeatureReportSizeKey))")
            let battery = property(s, "BatteryPercent") ?? search(s, "BatteryPercent")
            lines.append("BatteryPercent: \(battery.map { "\($0)" } ?? "—")")
            if let descriptor = property(s, kIOHIDReportDescriptorKey) as? Data {
                lines.append("Report descriptor (\(descriptor.count) bytes):")
                let hex = descriptor.map { String(format: "%02X", $0) }
                for start in stride(from: 0, to: hex.count, by: 32) {
                    lines.append(hex[start..<min(start + 32, hex.count)].joined(separator: " "))
                }
            }
            lines.append("")
        }
        if lines.count == 3 { lines.append("No connected mouse found in the I/O Registry.") }
        lines.append(contentsOf: extra)
        return lines.joined(separator: "\n")
    }

    private static func compact(_ value: Any?) -> String {
        guard let pairs = value as? [[String: Any]] else { return "—" }
        return pairs.map { p in
            let page = (p[kIOHIDDeviceUsagePageKey] as? Int).map { String(format: "0x%X", $0) } ?? "?"
            let usage = (p[kIOHIDDeviceUsageKey] as? Int).map { String(format: "0x%X", $0) } ?? "?"
            return "\(page)/\(usage)"
        }.joined(separator: ", ")
    }
}

/// Keeps battery levels fresh for the UI and warns once when a mouse runs low.
final class BatteryWatcher {
    private var alerts: [String: LowBatteryAlert] = [:]
    private var lastScan: Date?
    private var lastDeviceIDs: [String] = []

    /// Levels for the connected mice, keyed by `DeviceInfo.id`. Scans at most once a minute,
    /// or at once when the set of mice changes.
    /// `bluetooth` holds levels read over Bluetooth by mouse name, used when macOS has none.
    func levels(for mice: [DeviceInfo], settings: EngineSettings, previous: [String: Int],
                bluetooth: [String: Int] = [:], force: Bool = false) -> [String: Int] {
        let ids = mice.map(\.id)
        if !force, ids == lastDeviceIDs, let lastScan, Date().timeIntervalSince(lastScan) < 60 { return previous }
        lastDeviceIDs = ids
        lastScan = Date()
        let records = MouseRegistry.batteries()
        var result: [String: Int] = [:]
        for d in mice {
            guard let percent = BatteryMatcher.level(for: d.key, in: records)
                    ?? BatteryMatcher.level(forName: d.name, in: bluetooth) else { continue }
            result[d.id] = percent
            var alert = alerts[d.id] ?? LowBatteryAlert()
            if alert.update(percent: percent, threshold: settings.lowBatteryPercent), settings.lowBatteryWarning {
                notifyLow(name: d.name, percent: percent)
            }
            alerts[d.id] = alert
        }
        return result
    }

    private func notifyLow(name: String, percent: Int) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else {
                AppLog.write("Low battery warning not shown: notifications are not allowed")
                return
            }
            let content = UNMutableNotificationContent()
            let level = percent.formatted(.percent)
            content.title = String(localized: "\(name) is running low")
            content.body = String(localized: "Battery at \(level). Charge it soon so your buttons keep working.")
            let request = UNNotificationRequest(identifier: "low-battery-\(name)", content: content, trigger: nil)
            center.add(request)
        }
    }
}
