import XCTest
@testable import ClicksmithCore

final class BatteryTests: XCTestCase {
    private let rival = DeviceKey(vendorID: 0x0111, productID: 0x1872, serial: "aa-bb")

    func testRegistryValuesBecomePercents() {
        XCTAssertEqual(BatteryMatcher.percent(from: 72), 72)
        XCTAssertEqual(BatteryMatcher.percent(from: NSNumber(value: 5)), 5)
        XCTAssertNil(BatteryMatcher.percent(from: 255), "out of range means unknown")
        XCTAssertNil(BatteryMatcher.percent(from: "72"))
        XCTAssertNil(BatteryMatcher.percent(from: nil))
    }

    func testMatchingPrefersTheSameSerial() {
        let records = [BatteryRecord(vendorID: 0x0111, productID: 0x1872, serial: "cc-dd", percent: 20),
                       BatteryRecord(vendorID: 0x0111, productID: 0x1872, serial: "aa-bb", percent: 80)]
        XCTAssertEqual(BatteryMatcher.level(for: rival, in: records), 80)
    }

    func testOneMouseOfAModelMatchesWithoutSerial() {
        let records = [BatteryRecord(vendorID: 0x0111, productID: 0x1872, serial: nil, percent: 64)]
        XCTAssertEqual(BatteryMatcher.level(for: rival, in: records), 64)
        XCTAssertNil(BatteryMatcher.level(for: DeviceKey(vendorID: 0x046D, productID: 0xB023), in: records))
    }

    func testTwoIdenticalMiceWithoutSerialsShowNothing() {
        let records = [BatteryRecord(vendorID: 1, productID: 2, serial: nil, percent: 10),
                       BatteryRecord(vendorID: 1, productID: 2, serial: "x", percent: 90)]
        XCTAssertNil(BatteryMatcher.level(for: DeviceKey(vendorID: 1, productID: 2), in: records))
    }

    func testBluetoothLevelsMatchByName() {
        XCTAssertEqual(BatteryMatcher.level(forName: "Rival 3 Wireless Gen 2", in: ["rival 3 wireless gen 2": 58]), 58)
        XCTAssertEqual(BatteryMatcher.level(forName: "Rival 3 Wireless Gen 2", in: ["Rival 3 Wireless Gen 2 Mouse": 41]), 41)
        XCTAssertNil(BatteryMatcher.level(forName: "Rival 3 Wireless Gen 2", in: ["MX Master 3S": 90]))
        XCTAssertNil(BatteryMatcher.level(forName: "Mouse", in: ["Mouse A": 10, "Mouse B": 20]), "two close names: unknown")
    }

    func testLowBatteryWarnsOnceUntilCharged() {
        var alert = LowBatteryAlert()
        XCTAssertFalse(alert.update(percent: 40, threshold: 15))
        XCTAssertTrue(alert.update(percent: 15, threshold: 15))
        XCTAssertFalse(alert.update(percent: 14, threshold: 15))
        XCTAssertFalse(alert.update(percent: 17, threshold: 15), "a wobble above the threshold doesn't re-arm")
        XCTAssertFalse(alert.update(percent: 13, threshold: 15))
        XCTAssertFalse(alert.update(percent: 30, threshold: 15), "charged: re-armed, but 30 % is fine")
        XCTAssertTrue(alert.update(percent: 12, threshold: 15))
    }

    func testSymbols() {
        XCTAssertEqual(BatteryDisplay.symbol(100), "battery.100percent")
        XCTAssertEqual(BatteryDisplay.symbol(50), "battery.50percent")
        XCTAssertEqual(BatteryDisplay.symbol(5), "battery.0percent")
    }

    func testOldSettingsGetBatteryDefaults() throws {
        let s = try JSONDecoder().decode(EngineSettings.self, from: Data("{}".utf8))
        XCTAssertTrue(s.lowBatteryWarning)
        XCTAssertEqual(s.lowBatteryPercent, 15)
    }
}
