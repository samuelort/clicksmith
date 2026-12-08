import Foundation

/// Lifecycle and error logging only. Never logs button presses or keystrokes.
/// Writes to stderr, which the engine points at its log file at startup.
enum EngineLog {
    private static let queue = DispatchQueue(label: "app.clicksmith.engine.log", qos: .utility)

    static func write(_ message: String) {
        let line = "\(Date().formatted(.iso8601)) \(message)\n"
        queue.async {
            line.utf8CString.withUnsafeBufferPointer { p in
                guard let base = p.baseAddress else { return }
                _ = Darwin.write(STDERR_FILENO, base, p.count - 1)   // without the trailing NUL
            }
        }
    }
}
