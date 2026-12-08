import XCTest
@testable import ClicksmithCore

/// Real configuration files on disk, as earlier versions wrote them.
final class ConfigFixtureTests: XCTestCase {
    private func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"),
                                "missing fixture \(name).json")
        return try Data(contentsOf: url)
    }

    func testVersion1ConfigMigrates() throws {
        let c = try ConfigCodec.decode(fixture("config-1.0"))
        XCTAssertEqual(c.schemaVersion, ClicksmithConfig.currentSchemaVersion)
        XCTAssertEqual(c.mappings.count, 2)
        XCTAssertEqual(c.settings.duplicateGuardMs, 250, "a value the user saved is kept")
        XCTAssertTrue(c.settings.emergencyHotKeyEnabled, "settings missing in 1.0 get defaults")

        let dpi = c.mappings[0]
        XCTAssertEqual(dpi.button, KnownDevices.rivalDPI)
        XCTAssertEqual(dpi.defaultAction, .sending(.screenshot))

        let back = c.mappings[1]
        XCTAssertNil(back.defaultAction)
        XCTAssertEqual(back.action(forBundleID: "com.microsoft.teams2")?.blockOriginal, true)
        XCTAssertEqual(back.action(forBundleID: "us.zoom.xos"), ButtonAction(kind: .nothing, blockOriginal: true))

        let compiled = CompiledConfig(c)
        XCTAssertEqual(compiled.suppressedSystemButtons(bundleID: "com.microsoft.teams2"), [3])
        XCTAssertEqual(compiled.suppressedSystemButtons(bundleID: "us.zoom.xos"), [3])
        XCTAssertTrue(compiled.suppressedSystemButtons(bundleID: "com.apple.Safari").isEmpty)
        XCTAssertEqual(compiled.watched(for: KnownDevices.rival, bundleID: "us.zoom.xos").count, 1,
                       "a disabled button is blocked, not watched")
    }

    func testVersion2ConfigLoadsEveryActionKind() throws {
        let c = try ConfigCodec.decode(fixture("config-2.0"))
        XCTAssertEqual(c.mappings.count, 4)
        XCTAssertEqual(c.settings.wakeRestartDelay, 2.5)
        XCTAssertNotNil(c.settings.diagnosticModeUntil)
        XCTAssertEqual(c.mappings[0].defaultAction?.mediaKey, .playPause)
        XCTAssertEqual(c.mappings[2].defaultAction?.text, "Med vänlig hälsning,\nSamuel")
        XCTAssertEqual(c.mappings[2].overrides.first?.action.kind, .openApp)

        let compiled = CompiledConfig(c)
        XCTAssertEqual(compiled.mappings.count, 3, "the disabled MX Master mapping is dropped")
        let serialRival = DeviceKey(vendorID: 273, productID: 6258, serial: "RV3-0042")
        let otherRival = DeviceKey(vendorID: 273, productID: 6258, serial: "RV3-0099")
        XCTAssertEqual(compiled.watched(for: serialRival, bundleID: nil).count, 2, "DPI (serial) + Forward")
        XCTAssertEqual(compiled.watched(for: otherRival, bundleID: nil).count, 1, "Forward only")
        XCTAssertEqual(compiled.watched(for: otherRival, bundleID: "com.microsoft.teams2").count, 2, "Back fires in Teams")
        XCTAssertEqual(compiled.suppressedSystemButtons(bundleID: "com.apple.Safari"), [4],
                       "the Safari override is disabled, so Forward's default (blocking) applies")
    }

    func testRoundTripIsStable() throws {
        for name in ["config-1.0", "config-2.0"] {
            let c = try ConfigCodec.decode(fixture(name))
            let saved = try ConfigCodec.encoder().encode(c)
            XCTAssertEqual(try ConfigCodec.decode(saved), c, name)
            XCTAssertEqual(try ConfigCodec.encoder().encode(ConfigCodec.decode(saved)), saved, "\(name): saving twice is byte-identical")
        }
    }

    func testFutureSchemaIsRejected() throws {
        XCTAssertThrowsError(try ConfigCodec.decode(fixture("config-future"))) { error in
            XCTAssertEqual(error as? ConfigError, .unsupportedSchema(99))
        }
    }

    func testInvalidMaskIsRejected() throws {
        XCTAssertThrowsError(try ConfigCodec.decode(fixture("config-invalid-mask"))) { error in
            guard case .invalid? = error as? ConfigError else { return XCTFail("expected .invalid, got \(error)") }
        }
    }

    func testNewConfigUsesShortRepeatGuard() {
        XCTAssertEqual(EngineSettings().duplicateGuardMs, 50)
        XCTAssertNoThrow(try ConfigCodec.validate(ClicksmithConfig()))
    }
}
