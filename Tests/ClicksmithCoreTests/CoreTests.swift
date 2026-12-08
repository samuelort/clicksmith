import XCTest
@testable import ClicksmithCore

/// The shared core checks, also run without XCTest by ClicksmithSelfTest. Each failing check
/// is reported by name; the dedicated test files cover what the self-test can't.
final class CoreTests: XCTestCase {
    func testAllCoreChecks() {
        for (name, passed) in CoreChecks.all() {
            XCTAssertTrue(passed, "core check failed: \(name)")
        }
    }

    func testCheckNamesAreUniqueAndNoneWereLost() {
        let names = CoreChecks.all().map(\.0)
        XCTAssertEqual(Set(names).count, names.count, "duplicate check names hide failures")
        XCTAssertGreaterThanOrEqual(names.count, 94, "core checks were removed")
    }
}
