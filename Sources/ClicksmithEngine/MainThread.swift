import Foundation

// Helpers for code that hops to the main thread from callbacks the compiler can't see are
// main-thread only (Darwin notifications, Carbon, timers, the input thread).

/// Runs `body` on the main thread, isolated to the main actor.
func onMain(_ body: @escaping @MainActor @Sendable () -> Void) {
    DispatchQueue.main.async { MainActor.assumeIsolated(body) }
}

/// Runs `body` on the main thread after `delay` seconds, isolated to the main actor.
func onMain(after delay: TimeInterval, _ body: @escaping @MainActor @Sendable () -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated(body) }
}
