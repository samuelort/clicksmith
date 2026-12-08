import Foundation
import ClicksmithCore

/// Coalesced, off-main-thread status file writer. All state is confined to its serial queue.
final class StatusWriter: @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.clicksmith.engine.status", qos: .utility)
    private var pending: EngineStatus?
    private var scheduled = false

    func write(_ status: EngineStatus) {
        queue.async {
            self.pending = status
            guard !self.scheduled else { return }
            self.scheduled = true
            self.queue.asyncAfter(deadline: .now() + 0.2) { self.flush() }
        }
    }

    func writeNow(_ status: EngineStatus) {
        queue.sync {
            self.pending = status
            self.flush()
        }
    }

    private func flush() {
        scheduled = false
        guard let p = pending else { return }
        pending = nil
        IPCFiles.write(p, to: ClicksmithPaths.status)
        DarwinNotify.post(IPCName.statusChanged)
    }
}
