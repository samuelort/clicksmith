import Foundation

// 2.1: device-specific knowledge lives in data, not in code paths. A profile names a model's
// extra buttons by where their bit sits in the HID report, so learning can suggest a label and
// the UI can place a hotspot. Adding a mouse means adding an entry here (or, later, a JSON file).

public struct DeviceProfile: Hashable, Sendable {
    public struct Button: Hashable, Sendable {
        public var button: ButtonID
        public var label: String
        /// The profile's main extra button, shown as the special hotspot on the mouse diagram.
        public var isSpecial: Bool

        public init(button: ButtonID, label: String, isSpecial: Bool = false) {
            self.button = button
            self.label = label
            self.isSpecial = isSpecial
        }
    }

    /// Model identity: vendor and product, any serial.
    public var model: DeviceKey
    public var name: String
    public var buttons: [Button]

    public init(model: DeviceKey, name: String, buttons: [Button]) {
        self.model = DeviceKey(vendorID: model.vendorID, productID: model.productID)
        self.name = name
        self.buttons = buttons
    }

    public func label(for button: ButtonID) -> String? {
        buttons.first { $0.button == button }?.label
    }

    public var specialButton: Button? { buttons.first(where: \.isSpecial) }
}

public enum DeviceProfiles {
    public static let rival3WirelessGen2 = DeviceProfile(
        model: DeviceKey(vendorID: 0x0111, productID: 0x1872),
        name: "Rival 3 Wireless Gen 2",
        buttons: [DeviceProfile.Button(button: ButtonID(reportID: 0x01, byteIndex: 1, mask: 0x20),
                                       label: "DPI Button", isSpecial: true)])

    public static let all: [DeviceProfile] = [rival3WirelessGen2]

    /// The profile for a connected device, matched by model (serial ignored).
    public static func profile(for device: DeviceKey) -> DeviceProfile? {
        all.first { $0.model.matches(DeviceKey(vendorID: device.vendorID, productID: device.productID)) }
    }
}
