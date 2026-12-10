import Foundation
import IOKit.hid
import ClicksmithCore

/// Per-device state. Owned by the input service; the report callback receives it as an opaque pointer.
final class DeviceState {
    let device: IOHIDDevice
    let key: DeviceKey
    let name: String
    let builtIn: Bool
    let infoID: String
    /// Stable number for this connection, so press styles keep two mice apart.
    let slot: Int
    /// True while an input-report callback is registered.
    var listening = false
    let buffer: UnsafeMutablePointer<UInt8>
    let length: Int
    /// Previous report per report ID, preallocated so the hot path never allocates.
    private var previous: [UInt32: UnsafeMutablePointer<UInt8>] = [:]
    var watched: [WatchedButton] = []
    var tracker = VolatilityTracker()
    weak var service: InputService?

    init(device: IOHIDDevice, key: DeviceKey, name: String, builtIn: Bool, infoID: String, slot: Int,
         service: InputService) {
        self.slot = slot
        self.device = device
        self.key = key
        self.name = name
        self.builtIn = builtIn
        self.infoID = infoID
        self.service = service
        let reported = IOHIDDeviceGetProperty(device, kIOHIDMaxInputReportSizeKey as CFString) as? Int ?? 64
        length = min(max(reported, 8), 4096)
        buffer = .allocate(capacity: length)
        buffer.initialize(repeating: 0, count: length)
    }

    /// Forget previous reports so a re-attached device starts from a clean state.
    func resetPrevious() {
        for (_, p) in previous { p.update(repeating: 0, count: length) }
    }

    func previousBuffer(for reportID: UInt32) -> UnsafeMutablePointer<UInt8> {
        if let p = previous[reportID] { return p }
        let p = UnsafeMutablePointer<UInt8>.allocate(capacity: length)
        p.initialize(repeating: 0, count: length)
        previous[reportID] = p
        return p
    }

    deinit {
        buffer.deinitialize(count: length)
        buffer.deallocate()
        for (_, p) in previous { p.deinitialize(count: length); p.deallocate() }
    }
}

/// What the input thread needs from the configuration and the frontmost app.
/// Built on the main thread and handed over whole, so the two threads never share mutable state.
struct InputContext: Sendable {
    var compiled: CompiledConfig
    var bundleID: String?
    var active: Bool
    var repeatGuardMs: Int
    var diagnostic: Bool
    var suppressedButtons: Set<Int>
}

/// What the main thread shows in the status file, sent from the input thread after each change.
struct InputSnapshot: Sendable {
    var devices: [DeviceInfo] = []
    var listeningDevices = 0
    var suppressionActive = false
    var hidStarted: Date?
    var lastEnumeration: Date?
}

/// Diagnostic-mode processing time, HID callback to event posted.
struct LatencyStats: Sendable {
    var avgMicros: Double
    var maxMicros: Double
}

/// Owns everything on the input path: the IOHID manager, connected devices, press dispatch,
/// button learning and the suppression tap. Every stored property is touched only on the
/// input thread. Public methods may be called from the main thread; they hop over with
/// `thread.async`, and results come back on the main queue through the callbacks.
///
/// `@unchecked Sendable`: confined to the input thread by construction (see `InputThread`).
final class InputService: @unchecked Sendable {
    private let thread: InputThread
    private let dispatcher: PressDispatcher
    private let suppressor: Suppressor

    // Callbacks, always invoked on the main queue.
    var onSnapshot: (@MainActor @Sendable (InputSnapshot) -> Void)?
    var onLearnResult: (@MainActor @Sendable (LearnResult) -> Void)?
    var onHIDFailure: (@MainActor @Sendable (IOReturn) -> Void)?

    // Input-thread state
    private var manager: IOHIDManager?
    private var devices: [ObjectIdentifier: DeviceState] = [:]
    private var deviceInfos: [String: DeviceInfo] = [:]
    private var context = InputContext(compiled: CompiledConfig(ClicksmithConfig()), bundleID: nil, active: true,
                                       repeatGuardMs: EngineSettings().duplicateGuardMs, diagnostic: false,
                                       suppressedButtons: [])
    private var snapshot = InputSnapshot()
    private var nextSlot = 1
    /// Fires when a press style's double-press window or hold time ends (see `PressDispatcher.tick`).
    private var styleTimer: CFRunLoopTimer?

    // Learning
    private var learnRequest: LearnRequest?
    private var learner = ButtonLearner()
    private var learned: [DetectedButton] = []
    private var armAt: UInt64 = 0

    // Diagnostic-mode latency
    private var latencyCount = 0
    private var latencySumNs: Double = 0
    private var latencyMaxNs: Double = 0
    private let timebase: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom)
    }()

    init(thread: InputThread, performer: ActionPerforming) {
        self.thread = thread
        dispatcher = PressDispatcher(performer: performer, repeatGuardMs: EngineSettings().duplicateGuardMs)
        suppressor = Suppressor(runLoop: thread.cfRunLoop)
    }

    // MARK: - Called from the main thread

    func openHID() { thread.async { self.openHIDOnInput() } }

    func apply(_ context: InputContext) { thread.async { self.applyOnInput(context) } }

    func beginLearning(_ request: LearnRequest) { thread.async { self.beginLearningOnInput(request) } }

    /// Stops learning and returns what was detected, on the main queue.
    func endLearning(_ completion: @escaping @MainActor @Sendable ([DetectedButton]) -> Void) {
        thread.async {
            let found = self.learned
            self.learnRequest = nil
            self.updateAllListening()
            self.publish()
            onMain { completion(found) }
        }
    }

    /// Average and maximum processing time in microseconds, on the main queue; nil when nothing was measured.
    func readLatency(_ completion: @escaping @MainActor @Sendable (LatencyStats?) -> Void) {
        thread.async {
            let value = self.latencyCount > 0
                ? LatencyStats(avgMicros: self.latencySumNs / Double(self.latencyCount) / 1000,
                               maxMicros: self.latencyMaxNs / 1000)
                : nil
            onMain { completion(value) }
        }
    }

    /// Removes the event tap before the process exits, and lets go of any modifier keys a held
    /// button is pressing. Waits at most one second.
    func shutdown() {
        thread.sync(timeout: 1) {
            self.dispatcher.cancelStyles()
            self.suppressor.remove()
        }
    }

    // MARK: - HID (input thread)

    private func openHIDOnInput() {
        guard manager == nil else { return }
        let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [[String: Any]] = [
            [kIOHIDDeviceUsagePageKey as String: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey as String: kHIDUsage_GD_Mouse],
            [kIOHIDDeviceUsagePageKey as String: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey as String: kHIDUsage_GD_Pointer]
        ]
        IOHIDManagerSetDeviceMatchingMultiple(m, matching as CFArray)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(m, { context, result, _, device in
            guard result == kIOReturnSuccess, let context else { return }
            Unmanaged<InputService>.fromOpaque(context).takeUnretainedValue().add(device)
        }, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(m, { context, _, _, device in
            guard let context else { return }
            Unmanaged<InputService>.fromOpaque(context).takeUnretainedValue().remove(device)
        }, ctx)
        IOHIDManagerScheduleWithRunLoop(m, thread.cfRunLoop, CFRunLoopMode.defaultMode.rawValue)

        // Non-exclusive: the mouse keeps working normally for macOS.
        let result = IOHIDManagerOpen(m, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else {
            IOHIDManagerUnscheduleFromRunLoop(m, thread.cfRunLoop, CFRunLoopMode.defaultMode.rawValue)
            onMain { self.onHIDFailure?(result) }
            return
        }
        manager = m
        snapshot.hidStarted = Date()
        EngineLog.write("HID manager started on the input thread")

        // Explicit enumeration (v3.4/v3.5 finding): don't rely on matching callbacks alone.
        let set = IOHIDManagerCopyDevices(m) as? Set<IOHIDDevice> ?? []
        for d in set { add(d) }
        snapshot.lastEnumeration = Date()
        let listening = devices.values.filter(\.listening).count
        EngineLog.write("HID enumeration: \(set.count) pointing devices, \(listening) read")
        publish()
    }

    private func add(_ device: IOHIDDevice) {
        let id = ObjectIdentifier(device)
        guard devices[id] == nil else { return }
        func prop(_ key: String) -> Any? { IOHIDDeviceGetProperty(device, key as CFString) }
        let key = DeviceKey(vendorID: prop(kIOHIDVendorIDKey) as? Int ?? 0,
                            productID: prop(kIOHIDProductIDKey) as? Int ?? 0,
                            serial: prop(kIOHIDSerialNumberKey) as? String)
        let name = (prop(kIOHIDProductKey) as? String) ?? "Mouse \(key.shortID)"
        var declared = 0
        let buttonMatch = [kIOHIDElementUsagePageKey as String: kHIDPage_Button] as CFDictionary
        if let elements = IOHIDDeviceCopyMatchingElements(device, buttonMatch, IOOptionBits(kIOHIDOptionsTypeNone)) {
            declared = CFArrayGetCount(elements)
        }

        let transport = prop(kIOHIDTransportKey) as? String
        let builtInProp = (prop(kIOHIDBuiltInKey) as? NSNumber)?.boolValue ?? false
        let builtIn = AttachPolicy.looksBuiltIn(builtInProperty: builtInProp, transport: transport)
        let info = DeviceInfo(key: key, name: name, manufacturer: prop(kIOHIDManufacturerKey) as? String,
                              transport: transport, declaredButtons: declared,
                              connected: true, lastConnected: Date(), builtIn: builtIn)

        let state = DeviceState(device: device, key: key, name: name, builtIn: builtIn, infoID: info.id,
                                slot: nextSlot, service: self)
        nextSlot += 1
        state.watched = context.compiled.watched(for: key, bundleID: context.bundleID)
        devices[id] = state
        deviceInfos[info.id] = info
        updateListening(state)
        EngineLog.write("Device connected: \(name) [\(key.shortID)]\(builtIn ? " (built-in)" : "")\(state.listening ? "" : " — idle, not read")")
        publish()
    }

    private func remove(_ device: IOHIDDevice) {
        let id = ObjectIdentifier(device)
        guard let s = devices[id] else { return }
        if s.listening { IOHIDDeviceRegisterInputReportCallback(device, s.buffer, s.length, nil, nil) }
        s.listening = false
        dispatcher.cancelStyles(device: s.slot)
        scheduleStyleTimer()
        devices[id] = nil
        if !devices.values.contains(where: { $0.key == s.key }) {
            deviceInfos[s.infoID]?.connected = false
            deviceInfos[s.infoID]?.listening = false
        }
        EngineLog.write("Device disconnected: \(s.name) (\(devices.count) active)")
        publish()
    }

    // MARK: - Listening: built-in trackpads/keyboards are only read when needed

    private func learningTargets(_ s: DeviceState) -> Bool {
        guard let req = learnRequest else { return false }
        return req.device.map { $0.matches(s.key) } ?? true
    }

    private func updateListening(_ s: DeviceState) {
        let want = AttachPolicy.shouldListen(builtIn: s.builtIn, hasWatchedButtons: !s.watched.isEmpty,
                                             learningTargetsDevice: learningTargets(s))
        guard want != s.listening else { return }
        if want {
            s.resetPrevious()
            IOHIDDeviceRegisterInputReportCallback(s.device, s.buffer, s.length, { context, result, _, _, reportID, report, length in
                guard result == kIOReturnSuccess, let context else { return }
                let st = Unmanaged<DeviceState>.fromOpaque(context).takeUnretainedValue()
                st.service?.handleReport(st, reportID: reportID, report: report, length: length)
            }, Unmanaged.passUnretained(s).toOpaque())
        } else {
            IOHIDDeviceRegisterInputReportCallback(s.device, s.buffer, s.length, nil, nil)
        }
        s.listening = want
        // A model can expose several HID interfaces; the device counts as read if any is.
        deviceInfos[s.infoID]?.listening = devices.values.contains { $0.infoID == s.infoID && $0.listening }
    }

    private func updateAllListening() {
        for (_, s) in devices { updateListening(s) }
    }

    // MARK: - Hot path (input thread, no allocation, no I/O)

    @inline(__always)
    fileprivate func handleReport(_ s: DeviceState, reportID: UInt32, report: UnsafeMutablePointer<UInt8>, length: Int) {
        let n = min(length, s.length)
        guard n > 0 else { return }
        let diagnostic = context.diagnostic
        let t0 = diagnostic ? mach_absolute_time() : 0
        let rid = UInt8(truncatingIfNeeded: reportID)
        let prev = s.previousBuffer(for: reportID)

        // Keep learning which bytes are movement noise (cheap: early exit once volatile).
        let start = rid == 0 ? 0 : 1
        if n > start {
            for i in start..<n where report[i] != prev[i] {
                s.tracker.observe(reportID: rid, byte: i, old: prev[i], new: report[i])
            }
        }

        if learnRequest != nil {
            learnObserve(s, rid: rid, report: report, prev: prev, n: n)
        } else {
            let fired = dispatcher.handle(s.watched, device: s.slot, reportID: rid, report: report, previous: prev,
                                          count: n, now: DispatchTime.now().uptimeNanoseconds)
            if fired {
                if diagnostic { recordLatency(since: t0) }
                scheduleStyleTimer()
            }
        }
        memcpy(prev, report, n)
    }

    // MARK: - Press-style timer (input thread)

    /// Points the timer at the dispatcher's next deadline, or parks it far in the future.
    private func scheduleStyleTimer() {
        guard let deadline = dispatcher.nextDeadline else {
            if let t = styleTimer { CFRunLoopTimerSetNextFireDate(t, CFAbsoluteTimeGetCurrent() + 1e8) }
            return
        }
        let t: CFRunLoopTimer
        if let existing = styleTimer {
            t = existing
        } else {
            // Repeating with a huge interval so it is never invalidated; the fire date is set by hand.
            t = CFRunLoopTimerCreateWithHandler(kCFAllocatorDefault, CFAbsoluteTimeGetCurrent() + 1e8, 1e8, 0, 0) { [weak self] _ in
                self?.styleTimerFired()
            }
            CFRunLoopAddTimer(thread.cfRunLoop, t, .commonModes)
            styleTimer = t
        }
        let now = DispatchTime.now().uptimeNanoseconds
        let delay = deadline > now ? Double(deadline - now) / 1e9 : 0
        CFRunLoopTimerSetNextFireDate(t, CFAbsoluteTimeGetCurrent() + delay)
    }

    private func styleTimerFired() {
        dispatcher.tick(now: DispatchTime.now().uptimeNanoseconds)
        scheduleStyleTimer()
    }

    private func recordLatency(since t0: UInt64) {
        let ns = Double(mach_absolute_time() &- t0) * timebase
        latencyCount += 1
        latencySumNs += ns
        latencyMaxNs = max(latencyMaxNs, ns)
    }

    // MARK: - Context (input thread)

    private func applyOnInput(_ new: InputContext) {
        if context.diagnostic && !new.diagnostic {
            latencyCount = 0; latencySumNs = 0; latencyMaxNs = 0
        }
        context = new
        dispatcher.active = new.active
        dispatcher.timing = new.compiled.pressTiming
        dispatcher.setRepeatGuard(ms: new.repeatGuardMs)
        scheduleStyleTimer()
        for (_, s) in devices { s.watched = new.compiled.watched(for: s.key, bundleID: new.bundleID) }
        updateAllListening()
        suppressor.update(new.active ? new.suppressedButtons : [])
        publish()
    }

    // MARK: - Learning (input thread)

    private func beginLearningOnInput(_ req: LearnRequest) {
        dispatcher.cancelStyles()
        scheduleStyleTimer()
        learnRequest = req
        learned = []
        learner = ButtonLearner()
        learner.armed = false
        // Short arming delay so the click on "Learn" itself is never captured.
        armAt = DispatchTime.now().uptimeNanoseconds + 300_000_000
        updateAllListening()
        publish()
    }

    private func learnObserve(_ s: DeviceState, rid: UInt8, report: UnsafeMutablePointer<UInt8>,
                              prev: UnsafeMutablePointer<UInt8>, n: Int) {
        guard let req = learnRequest else { return }
        if let d = req.device, !d.matches(s.key) { return }
        if !learner.armed && DispatchTime.now().uptimeNanoseconds >= armAt { learner.armed = true }
        let previous = Array(UnsafeBufferPointer(start: prev, count: n))
        let current = Array(UnsafeBufferPointer(start: report, count: n))
        let found = learner.observe(reportID: rid, previous: previous, current: current, tracker: s.tracker)
        guard !found.isEmpty else { return }
        for b in found {
            let detected = DetectedButton(device: s.key, deviceName: s.name, button: b)
            if !learned.contains(where: { $0.id == detected.id }) { learned.append(detected) }
        }
        let finished = req.mode == .single
        let result = LearnResult(requestID: req.id, buttons: learned, finished: finished)
        if finished {
            learnRequest = nil
            updateAllListening()
            publish()
        }
        onMain { self.onLearnResult?(result) }
    }

    // MARK: - Status (input thread)

    private func publish() {
        snapshot.devices = deviceInfos.values.sorted { $0.name < $1.name }
        snapshot.listeningDevices = devices.values.filter(\.listening).count
        snapshot.suppressionActive = suppressor.isActive
        let copy = snapshot
        onMain { self.onSnapshot?(copy) }
    }
}
