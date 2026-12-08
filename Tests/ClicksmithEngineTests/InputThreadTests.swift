import XCTest
@testable import ClicksmithEngine

/// The input thread is what keeps clicks independent of the main thread, so check that work
/// really runs there, in order, and that it keeps running while the main thread is blocked.
final class InputThreadTests: XCTestCase {
    func testWorkRunsOnTheInputThreadInOrder() {
        let input = InputThread()
        input.start()
        let done = expectation(description: "blocks ran")
        var order: [Int] = []
        var ranOffMain = true
        var ranOnInput = true
        for i in 0..<100 {
            input.async {
                ranOffMain = ranOffMain && !Thread.isMainThread
                ranOnInput = ranOnInput && input.isCurrent
                order.append(i)
                if i == 99 { done.fulfill() }
            }
        }
        wait(for: [done], timeout: 5)
        XCTAssertTrue(ranOffMain)
        XCTAssertTrue(ranOnInput)
        XCTAssertEqual(order, Array(0..<100))
    }

    func testInputKeepsRunningWhileMainIsBlocked() {
        let input = InputThread()
        input.start()
        // Block the main thread for 300 ms, as a stalled AppKit or file write would,
        // and count how often the input thread got to run meanwhile.
        let lock = NSLock()
        var ticks = 0
        var stop = false
        func tick() {
            lock.lock(); ticks += 1; let s = stop; lock.unlock()
            if !s { input.async(tick) }
        }
        input.async(tick)
        Thread.sleep(forTimeInterval: 0.3)
        lock.lock(); stop = true; let counted = ticks; lock.unlock()
        XCTAssertGreaterThan(counted, 100, "the input thread must not depend on the main thread")
    }

    func testSyncWaitsAndTimesOut() {
        let input = InputThread()
        input.start()
        var value = 0
        XCTAssertTrue(input.sync(timeout: 2) { value = 7 })
        XCTAssertEqual(value, 7)
        input.async { Thread.sleep(forTimeInterval: 0.5) }
        XCTAssertFalse(input.sync(timeout: 0.05) {}, "sync gives up instead of hanging shutdown")
    }

    func testRunLoopIsUserInteractive() {
        let input = InputThread()
        input.start()
        let done = expectation(description: "qos read")
        var qos = QOS_CLASS_UNSPECIFIED
        input.async {
            qos = qos_class_self()
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(qos.rawValue, QOS_CLASS_USER_INTERACTIVE.rawValue)
    }
}
