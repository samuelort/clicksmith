import XCTest
@testable import ClicksmithCore

/// IPC files and the file-trust rules, in a private temporary folder.
final class IPCFileTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("clicksmith-ipc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func permissions(_ url: URL) throws -> Int {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs[.posixPermissions] as? NSNumber)?.intValue ?? -1
    }

    func testAtomicWriteIsOwnerOnly() throws {
        let url = dir.appendingPathComponent("status.json")
        try AtomicFile.write(Data("{}".utf8), to: url)
        XCTAssertEqual(try permissions(url), 0o600)
        XCTAssertTrue(FileTrust.isTrusted(url))
    }

    func testLearnResultRoundTrip() throws {
        let url = dir.appendingPathComponent("learn-result.json")
        let button = DetectedButton(device: KnownDevices.rival, deviceName: "Rival", button: KnownDevices.rivalDPI)
        let result = LearnResult(requestID: UUID(), buttons: [button], finished: true)
        let data = try ConfigCodec.encoder().encode(result)
        try AtomicFile.write(data, to: url)
        let read = try XCTUnwrap(IPCFiles.read(LearnResult.self, from: url))
        XCTAssertEqual(read, result)
        XCTAssertEqual(read.buttons.first?.suggestedLabel, "DPI Button")
    }

    func testEngineStatusRoundTrip() throws {
        let url = dir.appendingPathComponent("engine-status.json")
        var status = EngineStatus(engineVersion: "2.1.0", pid: 42)
        status.inputMonitoring = "granted"
        status.accessibility = true
        status.listeningDevices = 1
        status.latencyAvgMicros = 12.5
        try AtomicFile.write(ConfigCodec.encoder().encode(status), to: url)
        let read = try XCTUnwrap(IPCFiles.read(EngineStatus.self, from: url))
        XCTAssertEqual(read.engineVersion, "2.1.0")
        XCTAssertEqual(read.listeningDevices, 1)
        XCTAssertEqual(read.latencyAvgMicros, 12.5)
    }

    func testUntrustedFilesAreNotRead() throws {
        let good = dir.appendingPathComponent("resume-request.json")
        try AtomicFile.write(ConfigCodec.encoder().encode(ResumeRequest()), to: good)
        XCTAssertNotNil(IPCFiles.read(ResumeRequest.self, from: good))

        // Group-writable: another process could have planted it.
        try FileManager.default.setAttributes([.posixPermissions: 0o620], ofItemAtPath: good.path)
        XCTAssertNil(IPCFiles.read(ResumeRequest.self, from: good))

        // A link to a trusted file is still refused.
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: good.path)
        let link = dir.appendingPathComponent("link.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: good)
        XCTAssertNil(IPCFiles.read(ResumeRequest.self, from: link))

        // A directory is not a regular file.
        let folder = dir.appendingPathComponent("folder.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        XCTAssertFalse(FileTrust.isTrusted(folder))
    }

    func testOversizedAndMalformedFilesAreNotRead() throws {
        let big = dir.appendingPathComponent("big.json")
        try AtomicFile.write(Data(repeating: 0x20, count: 1_000_001), to: big)
        XCTAssertNil(IPCFiles.read(EngineStatus.self, from: big))

        let junk = dir.appendingPathComponent("junk.json")
        try AtomicFile.write(Data("{\"engineVersion\": 7".utf8), to: junk)
        XCTAssertNil(IPCFiles.read(EngineStatus.self, from: junk))
    }

    func testStaleResumeRequestIsNotFresh() {
        var old = ResumeRequest()
        old.at = Date(timeIntervalSinceNow: -60)
        XCTAssertFalse(old.isFresh)
        var future = ResumeRequest()
        future.at = Date(timeIntervalSinceNow: 60)
        XCTAssertFalse(future.isFresh, "a request dated in the future is refused too")
    }
}
