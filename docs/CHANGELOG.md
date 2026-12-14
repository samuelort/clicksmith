# Changelog (macOS)

The Windows app keeps its own changelog in `windows/docs/CHANGELOG.md`.
Versions follow the `VERSION` file; release tags are `v` plus that version.

## 3.0 (next beta, not released)

- **Battery over Bluetooth.** Mice whose level macOS doesn't show (such as the Rival 3 Wireless Gen 2) are read through the standard Bluetooth Battery Service. macOS asks once for Bluetooth permission, only when a Bluetooth mouse is connected. Read only: nothing is sent to the mouse.
- **Mouse report** now also lists the Bluetooth services and characteristics a mouse offers, to see whether lighting can be controlled.

## 3.0.0-beta.3

The first version that updates itself. Same features as Beta 2; this build carries the update key and is signed with Clicksmith's own certificate.

- **Install this one by hand** (drag it into Applications) and give the engine its two permissions one last time. From here on, **Check for Updates…** installs new versions for you, keeps your mappings and permissions, and restarts the engine.
- Signed with the stable "Clicksmith Release Signing" certificate instead of ad-hoc, so macOS recognises the engine after updates. Gatekeeper still asks for **Open Anyway** on a fresh download, as before.
- `docs/RELEASING.md`: how to ship a version, what releases depend on, a new Mac, and recovering lost keys. `setup-updates.sh` now refuses to make a second update key.

## 3.0.0-beta.2

Battery level for wireless mice, a low battery warning, a mouse report for adding lighting support, and in-app updates.

### Battery level

- **Battery for wireless mice.** The level macOS knows for a mouse (usually over Bluetooth) shows in the sidebar, the status card, the mouse page, the menu bar menu and Diagnostics. Amber at or below the warning level.
- **Low battery warning.** One notification when a mouse drops to 15 % (Settings › General › Battery), and not again until it has been charged.
- Read by the settings app from the I/O Registry: no permission needed, nothing is sent to the mouse, the engine and the input path are untouched. Mice on a 2.4 GHz dongle that only report through the maker's own protocol show no level yet.
- **Mouse report** in Diagnostics: copies what your mice declare to macOS (report sizes, battery, raw HID descriptor) for adding battery and lighting support. No button presses.

### Updates itself

- **Check for Updates…** in the menu bar menu and the Clicksmith menu, plus an Updates section in Settings › General (automatic checks, automatic install, beta versions). Built on Sparkle 2: the new version is downloaded, its EdDSA signature checked, swapped in place of the old app and relaunched.
- After any update, in the app or by dragging a new copy into Applications, Clicksmith notices the engine still runs the old build and restarts it by itself. The engine now reports its build number for this.
- Releases can be signed with a stable self-signed certificate (`scripts/setup-updates.sh`), so macOS keeps Input Monitoring and Accessibility across updates instead of asking again.
- Betas are offered only to people who include beta versions (on by default when you run one). Scheduled checks stay in the background instead of jumping in front of other apps.
- The release workflow signs each DMG for updates and adds it to the feed on the `appcast` branch.

## 3.0.0-beta.1

The first 3.0 preview, built on 2.0 RC 5: press styles. 2.0 final is still to come; this beta is for trying the new features.

### Press styles

One button, several meanings. Every mapping (and every app override) can add, next to the plain press:

- **Double press.** Press twice quickly for a second action. A single press then waits for the double-press time (300 ms by default) before it fires.
- **When held**, one of:
  - **Long press:** a second action once the button has been held for the hold time (400 ms by default).
  - **Hold as modifier keys:** ⌃ ⌥ ⇧ ⌘ stay down while the button is held, so hold Back and click for a ⌘-click. A quick tap is still the plain press.
  - **Hold and swipe:** hold, move the mouse up, down, left or right and let go. New swipes start with Mission Control, app windows and moving between Spaces.
  - **Action ring:** after the hold time a ring of up to eight actions opens at the pointer, drawn in Liquid Glass on macOS 26. Point at one and let go; let go in the middle to cancel.
- Buttons with press styles show small badges in the main window. Timing lives in Settings › General › Press styles.
- Standard buttons (middle, back, forward) with press styles have their normal click blocked so it can't fire on every press; a plain press clicks it again unless you chose to block it. Left and right click never get press styles.
- Safety: held modifier keys are released when mappings pause, the mouse disconnects, learning starts or the engine quits. A gesture keeps its settings until you let go, even if the front app changes mid-hold.
- Config: new optional `styles` on mappings and app overrides, and `doublePressMs` / `holdMs` in settings. Files from 2.0 load unchanged; 2.0 ignores the new fields.

## 2.0.0-rc.5

The premium look: the Glöd icon, a status-first main window, and polish for first run, settings and the menu bar.

### New icon: Glöd

- **New app icon.** A copper tile that glows like hot metal, a porcelain mouse and a scroll wheel lit like an ember. It stands out in the Dock in light and dark, and stays clear at 16 and 32 px.
- **macOS 26:** the layered icon is rebuilt from the same art (gradient tile, mouse and glow layers), so Liquid Glass, dark, clear and tinted appearances come from one design. macOS 13–15 get the classic icon.
- **Menu bar symbols** change shape, not only shade: active has a lit wheel, paused shows two bars, stopped has a slash.
- **Disk image:** the arrow now fades from copper to the icon's ember.
- All icon art is drawn by `scripts/icon/make-icon.py`, so it can be regenerated at any size.

### Main window

- **Status first.** The Overview opens with one status card: your mouse drawn with the mapped buttons in copper, how many buttons are mapped, the mouse and connection, uptime, the active profile and Pause all. The separate Engine and Mice cards are gone.
- **Mice in the sidebar**, like devices in Finder. Click one to open its buttons; disconnected mice are dimmed.
- **Shortcuts as keycaps.** ⇧⌘3 is shown as three small keys everywhere a mapping is listed.
- **Choosing an action is one click.** The mapping editor shows the five kinds of action as tiles instead of a menu.
- **A glow for live moments.** The button being learned, and the new-mapping sheet while it listens, glow in the icon's ember colour, with a ring that stops under Reduce Motion.
- Calmer cards (hairline edges) and a new empty state when no mouse is found.

### First run, settings and menu bar

- **Welcome** shows the three promises (private, light, safe) as cards, and the last step shows the app icon with a check.
- **Permissions show one next step.** The first permission still missing gets an amber edge and the only prominent button; allowed ones turn green.
- **About** puts the privacy promise in a green pill under the version.
- **Menu bar menu** opens with the icon, name and status, and shows the active app profile.
- **Pause HUD.** Pausing or resuming, from the menu, the window or ⌃⌥⌘⎋, shows a short HUD in the middle of the screen, like the volume HUD.

## 2.0.0-rc.4

Everything from the 2.1 hardening and 2.2 polish work, in one release candidate.

### Look and feel (2.2)

- **Native Mac window.** System sidebar (Overview, Buttons, Apps), unified toolbar, and Liquid Glass on macOS 26. macOS 13–15 keep the previous look.
- **Separate Settings window (⌘,)** with General, Permissions, Diagnostics and About tabs, and a standard menu bar, so ⌘, ⌘W and copy and paste work.
- **Svenska.** The whole app is available in Swedish and English.
- **Shortcut labels follow your keyboard layout** (Å, Ä, Ö on Swedish), and holding fn is recorded.
- **Smoother permissions.** Buttons open the right System Settings pane, the checklist updates live, and the engine restarts by itself when needed.
- **VoiceOver** labels for the button list and text that follows the system text styles.
- **Layered app icon** on macOS 26, and calmer wording throughout.

### Engine and tests (2.1)

- **Clicks no longer wait for anything else.** Mouse input, button actions and the button-blocking event tap run on their own high-priority thread instead of the main thread, so a busy moment in the engine (a file write, an app switch, a notification) can't lag a click.
- **Fast repeated presses all count.** The repeat guard for new setups is 50 ms instead of 250 ms, so pressing Volume Up three times quickly raises the volume three times. Existing setups keep their value; change it in Settings › Behaviour.
- **The engine is a proper login item.** "Start at login" now registers the engine with macOS (SMAppService), so it appears by name in System Settings › General › Login Items and keeps working when the app is moved. Existing installs move over automatically; if macOS refuses (some ad-hoc signed builds), Clicksmith falls back to the 2.0 launch agent. The engine now writes its own log file.
- **Swift 6 concurrency checks.** The core and the engine compile under Swift 6's complete data-race checking; the engine coordinator is main-actor isolated and everything on the input path is confined to the input thread.
- **Device knowledge is data.** Model-specific button names, like the Rival 3's DPI button, now come from device profiles in the core instead of special cases in the code, so supporting another mouse means adding a profile.
- **Typing text no longer allocates per chunk** on the input path.
- **Tests.** New XCTest suites for press dispatch, real 1.0 and 2.0 configuration files, IPC files and file trust, malformed HID reports and configs (fuzzing), and the input thread. CI now fails on compiler warnings in the core and engine, reports test coverage, and runs swift-format as a report-only lint.

## 2.0.0-rc.3

- The disk image now opens in the designed install window. RC 2's release build could not find the DMG tool and fell back to a plain window.
- Release and CI builds fail if the DMG is plain or the app isn't universal.

## 2.0.0-rc.2

Second release candidate: the first one you can download and install without building it yourself.

- **Download and drag to install.** Each release ships a disk image with a designed window: drag Clicksmith onto Applications.
- **Runs on Intel and Apple silicon.** Release builds are universal.
- **New first-run guide.** Offers to move Clicksmith into Applications when it was opened from the disk image, starts the engine, checks both permissions live as you switch them on, and ends with tips and a shortcut to map your first button.
- **Calmer status.** The ready state now reads "Active".
- **Release pipeline.** Tags build, self-test, package and publish the DMG with a checksum. Developer ID signing and Apple notarization switch on automatically once the signing secrets are added to the repository.
- **One version number.** The `VERSION` file is the only place the version is set; the app, engine and scripts read it.
- macOS CI runs on the supported `macos-26` runner and also builds the DMG for every pull request.
- Removed one-time setup leftovers from the repository and fixed broken README links.

## 2.0.0-rc.1

First 2.0 release candidate.

- One health model drives every screen: ready, paused, missing permissions, no mouse or stopped.
- Open app only launches apps installed in an Applications or system folder.
- Settings › Diagnostics shows engine state, wake recovery, permissions and the devices being read.

## 1.2.6

- New overview page and transparent app icon.

## 1.2.4

- First public beta.
