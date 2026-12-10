# Architecture

Clicksmith deliberately separates configuration/UI from input handling.

## Processes

| Process | Responsibility | macOS permissions |
|---|---|---|
| `Clicksmith.app` | AppKit lifecycle, menu bar, SwiftUI settings, config and diagnostics | none |
| `Clicksmith Engine.app` | HID input, action posting, button suppression, wake recovery | Input Monitoring, Accessibility |

## Input hot path

`IOHID callback → watched-bit rising edge → repeat guard → action`

Shortcut and media-key posting must not perform file I/O, logging, script execution, networking or UI work.

## Threads in the engine (2.1)

| Thread | Owns | Talks to the other by |
|---|---|---|
| Input thread (`InputThread`, user-interactive QoS, own run loop) | `InputService`: IOHID manager, device report callbacks, `PressDispatcher`, button learning, the suppression event tap, `ActionPoster` | snapshots and learn results posted to the main queue |
| Main thread | `Engine`: configuration, frontmost app, emergency hot key, Darwin notifications, permissions timer, sleep/wake, status file | an `InputContext` value posted to the input run loop |

The two threads share no mutable state: the main thread builds an `InputContext` (compiled mappings, frontmost bundle ID, pause state, repeat guard, suppressed buttons) and hands it over whole. Nothing on the main thread, such as AppKit work, IPC or a slow status write, can delay a click or make macOS disable the event tap. On wake recovery the main thread asks the input thread to remove the tap (waiting at most one second) before exiting.

`PressDispatcher` and `ReportRouter` in ClicksmithCore hold the press logic without IOKit or CoreGraphics, so it is tested with synthetic reports and a recording `ActionPerforming`. The repeat guard defaults to 50 ms: long enough to swallow switch bounce, short enough that three quick Volume Up presses all count.

`CompiledConfig` pre-resolves mappings by physical device and frontmost bundle ID. App switches only rebuild watched lists when entering/leaving a profile that has overrides.

## Press styles (3.0)

A button whose mapping has `styles` (double press, long press, hold as modifier keys, hold and swipe, action ring) skips the fire-on-press path. `PressDispatcher` hands its presses and releases to a `PressStyleMachine` (ClicksmithCore, pure logic) keyed by device slot and button. Timed decisions run in `PressDispatcher.tick`, driven by one run-loop timer on the input thread that `InputService` points at `nextDeadline` after every styled event. A machine keeps the configuration it started with until it is idle, so an app switch mid-hold can't strand a modifier key; pausing, a disconnect, learning and shutdown call `cancelStyles`, which releases held modifiers and closes the ring.

Standard buttons with press styles are always in the suppression set; a plain press replays the original click (`ActionPoster.replayClick`) unless the user blocked it. Events the engine posts for this are marked in `eventSourceUserData` (`SyntheticEvent`) so the tap lets them through. Left and right click never get press styles.

The pointer is read with `CGEvent(source: nil).location` only on press and release of swipe and ring buttons. The ring is drawn by `ActionRing` on the engine's main thread (a non-activating panel, Liquid Glass on macOS 26); it highlights with the same `PointerGeometry.ringSlot` the input thread uses to decide, so what lights up is what fires.

## Device policy

All pointing devices can be enumerated for the UI. Input report callbacks are attached to external mice, and to built-in devices only when a mapping/learning operation needs them. This avoids spending CPU on trackpad motion that Clicksmith does not use.

## Per-app profiles

`NSWorkspace.didActivateApplicationNotification` provides the active bundle ID. Override priority is:

1. enabled override for exact bundle ID
2. default action
3. no action

## Engine lifecycle (2.1)

The build script bundles `Contents/Library/LaunchAgents/app.clicksmith.engine.plist` (`BundleProgram` points at the engine inside the app, `KeepAlive`, `RunAtLoad`). With "Start at login" on, `EngineController` registers it through `SMAppService.agent(plistName:)`; macOS lists the engine in Login Items and may ask the user to approve it there. If registration fails, it falls back to writing the same job into `~/Library/LaunchAgents` and remembers that in user defaults. With "Start at login" off, a session-only plist in Application Support is bootstrapped with `launchctl`. Restart is `launchctl kickstart -k` in every case. Because the bundled plist can't name a per-user log path, the engine points its own stderr at `~/Library/Logs/Clicksmith-engine.log`.

## Concurrency checking

ClicksmithCore and ClicksmithEngine build with `-strict-concurrency=complete`, and CI treats warnings as errors. `Engine` is `@MainActor`; `InputService`, `InputThread`, `StatusWriter` and `EmergencyHotKey` are `@unchecked Sendable` because each is confined to one thread or queue by construction, as their doc comments say.

## Wake recovery

Rather than attempting to repair a potentially stale HID stack after sleep, the engine records wake state, waits for the configurable delay, removes suppression and exits. `launchd` KeepAlive starts a fresh process, which creates a new `IOHIDManager` and explicitly enumerates devices.

## IPC

App → engine:
- `config.json`
- `learn-request.json`
- `resume-request.json`
- Darwin notifications as change pings

Engine → app:
- `engine-status.json`
- `learn-result.json`
- Darwin notification pings

Local IPC files live in `~/Library/Application Support/Clicksmith` and are validated for owner and permissions.


## Health model (2.0)

`HealthModel.evaluate` in ClicksmithCore turns engine status, permissions, pause flags and the number of connected mice into one `HealthState`. Priority: stopped → missing permissions → emergency pause → pause → no mouse → ready. The UI (`Health+AppState.swift`) only maps it to wording and colour, so every screen agrees and every rule is self-tested.

## Open-app policy (2.0)

`AppLocationPolicy` allows apps under /Applications, ~/Applications, /System/Applications, /System/Library/CoreServices and the Safari cryptex. The engine checks it before launching.
