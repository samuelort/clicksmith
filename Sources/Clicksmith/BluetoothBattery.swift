import Foundation
import CoreBluetooth
import ClicksmithCore

// 3.0: battery level of Bluetooth mice that macOS doesn't show itself. Many mice (the Rival 3
// Wireless Gen 2 among them) keep their level in the standard Bluetooth Battery Service
// (0x180F, Battery Level 0x2A19) without macOS putting it in the I/O Registry. The settings app
// attaches to the mouse that macOS already has connected and reads that one value. It never
// writes anything. macOS asks once for Bluetooth permission, and only when a Bluetooth mouse
// is connected.
//
// While reading, it also notes which Bluetooth services the mouse offers, for the mouse report.

final class BluetoothBattery: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    static let batteryService = CBUUID(string: "180F")
    static let batteryLevel = CBUUID(string: "2A19")
    static let hidService = CBUUID(string: "1812")

    /// Battery levels by the mouse's Bluetooth name.
    private(set) var levels: [String: Int] = [:]
    /// Services and characteristics seen on each mouse, for the mouse report.
    private(set) var services: [String: [String]] = [:]
    private(set) var stateText = "not started"
    var onChange: (() -> Void)?

    private var central: CBCentralManager?
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var lastRefresh: Date?

    /// Starts on first use, so people without a Bluetooth mouse never see the permission prompt.
    func refresh() {
        if central == nil {
            central = CBCentralManager(delegate: self, queue: nil)
            return
        }
        if let lastRefresh, Date().timeIntervalSince(lastRefresh) < 120 { return }
        attach()
    }

    private func attach() {
        guard let central, central.state == .poweredOn else { return }
        lastRefresh = Date()
        let found = central.retrieveConnectedPeripherals(withServices: [Self.batteryService, Self.hidService])
        stateText = "\(found.count) connected Bluetooth device(s) with battery or HID service"
        for p in found {
            peripherals[p.identifier] = p
            p.delegate = self
            if p.state == .connected {
                p.discoverServices(nil)
            } else {
                central.connect(p)
            }
        }
    }

    // MARK: CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: stateText = "on"; attach()
        case .unauthorized: stateText = "Bluetooth permission not given"
        case .poweredOff: stateText = "Bluetooth is off"
        case .unsupported: stateText = "unsupported"
        default: stateText = "waiting"
        }
        onChange?()
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        if let name = peripheral.name, levels.removeValue(forKey: name) != nil { onChange?() }
    }

    // MARK: CBPeripheralDelegate

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        for s in peripheral.services ?? [] {
            peripheral.discoverCharacteristics(nil, for: s)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        let name = peripheral.name ?? peripheral.identifier.uuidString
        let chars = (service.characteristics ?? []).map { c in
            "\(c.uuid.uuidString) [\(Self.describe(c.properties))]"
        }
        var list = services[name, default: []].filter { !$0.hasPrefix(service.uuid.uuidString + " ") }
        list.append("\(service.uuid.uuidString) (\(service.uuid)): " + (chars.isEmpty ? "no characteristics" : chars.joined(separator: ", ")))
        services[name] = list.sorted()
        guard service.uuid == Self.batteryService,
              let level = service.characteristics?.first(where: { $0.uuid == Self.batteryLevel }) else { return }
        peripheral.readValue(for: level)
        if level.properties.contains(.notify) { peripheral.setNotifyValue(true, for: level) }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid == Self.batteryLevel, let byte = characteristic.value?.first,
              let percent = BatteryMatcher.percent(from: Int(byte)), let name = peripheral.name else { return }
        if levels[name] != percent {
            levels[name] = percent
            onChange?()
        }
    }

    private static func describe(_ p: CBCharacteristicProperties) -> String {
        var parts: [String] = []
        if p.contains(.read) { parts.append("read") }
        if p.contains(.write) { parts.append("write") }
        if p.contains(.writeWithoutResponse) { parts.append("write-no-response") }
        if p.contains(.notify) { parts.append("notify") }
        if p.contains(.indicate) { parts.append("indicate") }
        return parts.joined(separator: " ")
    }

    /// Lines for the mouse report.
    var reportLines: [String] {
        var lines = ["## Bluetooth (CoreBluetooth: \(stateText))"]
        if services.isEmpty {
            lines.append("No services read yet. Copy the report again in a few seconds.")
        }
        for (name, list) in services.sorted(by: { $0.key < $1.key }) {
            lines.append("\(name): battery \(levels[name].map { "\($0) %" } ?? "—")")
            lines.append(contentsOf: list.map { "  " + $0 })
        }
        return lines
    }
}
