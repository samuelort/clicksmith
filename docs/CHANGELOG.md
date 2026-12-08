# Changelog (macOS)

The Windows app keeps its own changelog in `windows/docs/CHANGELOG.md`.
Versions follow the `VERSION` file; release tags are `v` plus that version.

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
