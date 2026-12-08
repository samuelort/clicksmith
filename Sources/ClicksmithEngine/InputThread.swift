import Foundation

/// A dedicated, high-priority thread with its own run loop for everything on the input path:
/// the IOHID manager, device report callbacks and the suppression event tap.
///
/// Before 2.1 these ran on the main run loop, shared with AppKit notifications, timers, IPC and
/// status writes, so any stall there delayed clicks (and a long one made macOS disable the tap).
/// Now the main thread only handles configuration and status; it hands work to this thread
/// with `async`, and this thread never waits on the main thread.
/// Sendable because its only mutable state is set once, before `start()` returns.
final class InputThread: @unchecked Sendable {
    private var thread: Thread?
    private var runLoop: CFRunLoop?
    private let ready = DispatchSemaphore(value: 0)

    /// The input thread's run loop. Only valid after `start()` returns.
    var cfRunLoop: CFRunLoop {
        guard let runLoop else { preconditionFailure("InputThread not started") }
        return runLoop
    }

    var isCurrent: Bool { Thread.current === thread }

    func start() {
        guard thread == nil else { return }
        let t = Thread { [weak self] in self?.threadMain() }
        t.name = "app.clicksmith.engine.input"
        t.qualityOfService = .userInteractive
        t.stackSize = 1 << 20
        thread = t
        t.start()
        ready.wait()
    }

    private func threadMain() {
        _ = pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0)
        runLoop = CFRunLoopGetCurrent()
        // A run loop with no sources returns at once; a far-future timer keeps it alive.
        let keepAlive = CFRunLoopTimerCreateWithHandler(kCFAllocatorDefault, .greatestFiniteMagnitude, 0, 0, 0) { _ in }
        CFRunLoopAddTimer(runLoop, keepAlive, .defaultMode)
        ready.signal()
        while true {
            autoreleasepool { _ = CFRunLoopRunInMode(.defaultMode, 1e9, false) }
        }
    }

    /// Runs `block` on the input thread soon. Safe to call from any thread.
    func async(_ block: @escaping () -> Void) {
        guard let runLoop else { return }
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue, block)
        CFRunLoopWakeUp(runLoop)
    }

    /// Runs `block` on the input thread and waits up to `timeout` for it to finish.
    /// For shutdown only (removing the event tap before exit). Never call it from the input thread.
    @discardableResult
    func sync(timeout: TimeInterval, _ block: @escaping () -> Void) -> Bool {
        if isCurrent { block(); return true }
        let done = DispatchSemaphore(value: 0)
        async { block(); done.signal() }
        return done.wait(timeout: .now() + timeout) == .success
    }
}
