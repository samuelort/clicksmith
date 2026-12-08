import XCTest
@testable import ClicksmithCore

final class DeviceProfileTests: XCTestCase {
    func testRivalProfileMatchesAnySerial() {
        let withSerial = DeviceKey(vendorID: 0x0111, productID: 0x1872, serial: "RV3-0042")
        XCTAssertEqual(DeviceProfiles.profile(for: withSerial)?.name, "Rival 3 Wireless Gen 2")
        XCTAssertTrue(KnownDevices.isRival3WirelessGen2(withSerial))
        XCTAssertEqual(KnownDevices.rival, DeviceKey(vendorID: 0x0111, productID: 0x1872))
    }

    func testUnknownMouseHasNoProfile() {
        XCTAssertNil(DeviceProfiles.profile(for: DeviceKey(vendorID: 0x046D, productID: 0xB034)))
        XCTAssertFalse(KnownDevices.isRival3WirelessGen2(DeviceKey(vendorID: 0x0111, productID: 0x1873)))
    }

    func testLabelsComeFromTheProfile() {
        let rival = DeviceProfiles.rival3WirelessGen2
        XCTAssertEqual(rival.specialButton?.button, KnownDevices.rivalDPI)
        XCTAssertEqual(SystemButton.suggestedLabel(for: KnownDevices.rivalDPI, device: rival.model), "DPI Button")
        // The same bit on another mouse is just a numbered button.
        let other = DeviceKey(vendorID: 1, productID: 1)
        XCTAssertEqual(SystemButton.suggestedLabel(for: KnownDevices.rivalDPI, device: other), "Button 6")
    }

    func testProfilesAreWellFormed() {
        for p in DeviceProfiles.all {
            XCTAssertNil(p.model.serial, p.name)
            XCTAssertLessThanOrEqual(p.buttons.filter(\.isSpecial).count, 1, p.name)
            for b in p.buttons {
                XCTAssertEqual(b.button.mask.nonzeroBitCount, 1, "\(p.name) \(b.label)")
                XCTAssertFalse(b.label.isEmpty)
            }
            XCTAssertEqual(Set(p.buttons.map(\.button)).count, p.buttons.count, "\(p.name): duplicate buttons")
        }
    }
}
