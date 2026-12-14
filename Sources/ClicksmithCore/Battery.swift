import Foundation

// 3.0: battery level of wireless mice. macOS keeps the level that a Bluetooth mouse reports
// (the standard Battery Service) in the I/O Registry as "BatteryPercent" on the mouse's HID
// device or one of its children. Reading it needs no permission and never touches the mouse,
// so the settings app reads it itself; the engine and the input path are not involved.
// Mice on a 2.4 GHz dongle usually report their battery only through the maker's own protocol,
// so they show no level here.

/// One battery level found in the I/O Registry.
public struct BatteryRecord: Hashable, Sendable {
    public var vendorID: Int
    public var productID: Int
    public var serial: String?
    public var percent: Int

    public init(vendorID: Int, productID: Int, serial: String?, percent: Int) {
        self.vendorID = vendorID
        self.productID = productID
        self.serial = (serial?.isEmpty ?? true) ? nil : serial
        self.percent = percent
    }

    public var key: DeviceKey { DeviceKey(vendorID: vendorID, productID: productID, serial: serial) }
}

public enum BatteryMatcher {
    /// Turns a raw registry value into a percent, or nil when it isn't one.
    public static func percent(from value: Any?) -> Int? {
        guard let value else { return nil }
        var n: Int?
        if let v = value as? Int { n = v } else if let v = value as? NSNumber { n = v.intValue }
        guard let n, (0...100).contains(n) else { return nil }
        return n
    }

    /// The level for `device`: the same serial first, then the same model when only one
    /// record of that model exists (two identical mice without serials can't be told apart).
    public static func level(for device: DeviceKey, in records: [BatteryRecord]) -> Int? {
        let model = records.filter { $0.vendorID == device.vendorID && $0.productID == device.productID }
        if let serial = device.serial, let exact = model.first(where: { $0.serial == serial }) { return exact.percent }
        let levels = Set(model.map(\.percent))
        return levels.count == 1 ? levels.first : nil
    }

    /// The level read over Bluetooth for a mouse named `name`. Bluetooth knows mice only by
    /// name: an exact match (ignoring case) first, then the one name that contains the other.
    public static func level(forName name: String, in byName: [String: Int]) -> Int? {
        let wanted = name.lowercased()
        if let exact = byName.first(where: { $0.key.lowercased() == wanted }) { return exact.value }
        let close = byName.filter { k, _ in
            let key = k.lowercased()
            return !key.isEmpty && (key.contains(wanted) || wanted.contains(key))
        }
        return close.count == 1 ? close.first?.value : nil
    }
}

/// Decides when to warn about a low battery: once when the level drops to the threshold, and
/// again only after it has come back up by a margin (charged), so a level that wobbles around
/// the threshold never nags.
public struct LowBatteryAlert: Hashable, Sendable {
    public static let rearmMargin = 10
    public private(set) var warned = false

    public init() {}

    /// Returns true when a warning should be shown now.
    public mutating func update(percent: Int, threshold: Int) -> Bool {
        if warned {
            if percent >= threshold + Self.rearmMargin { warned = false }
            return false
        }
        guard percent <= threshold else { return false }
        warned = true
        return true
    }
}

public enum BatteryDisplay {
    /// SF Symbol for a level, in the steps macOS itself uses.
    public static func symbol(_ percent: Int) -> String {
        switch percent {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    public static func isLow(_ percent: Int, threshold: Int) -> Bool { percent <= threshold }
}
