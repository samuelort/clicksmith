import AppKit
import ClicksmithCore

// Clicksmith Engine — background input engine, started by launchd (KeepAlive).
// Architecture inherited from the proven rival3-dpi v3.5:
//   IOHID callback → edge detection → in-memory lookup → event
//   wake → clean exit → launchd starts a fresh process → fresh IOHIDManager + explicit enumeration

if CommandLine.arguments.contains("--version") {
    print("Clicksmith Engine \(ClicksmithInfo.version)")
    exit(0)
}

umask(0o077)
signal(SIGPIPE, SIG_IGN)
ClicksmithPaths.ensureDirectory()
// 2.1: the Login Items launch agent bundled in the app can't name a per-user log path, so the
// engine appends its own stderr to the log file whenever it isn't attached to a terminal.
if isatty(STDERR_FILENO) == 0 {
    try? FileManager.default.createDirectory(at: ClicksmithPaths.logFile.deletingLastPathComponent(),
                                             withIntermediateDirectories: true)
    let fd = open(ClicksmithPaths.logFile.path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o600)
    if fd >= 0 { dup2(fd, STDERR_FILENO); close(fd) }
}
// launchd may create the log file with default permissions; keep it private.
try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: ClicksmithPaths.logFile.path)

// Single instance: a second copy (e.g. started by hand) exits immediately.
let lockFD = open(ClicksmithPaths.lock.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
if lockFD >= 0 && flock(lockFD, LOCK_EX | LOCK_NB) != 0 {
    EngineLog.write("Another engine instance is running; exiting")
    exit(0)
}

_ = pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0)

MainActor.assumeIsolated {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    let engine = Engine()
    engine.start()
    withExtendedLifetime(engine) { application.run() }
}
