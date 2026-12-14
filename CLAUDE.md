Read [CONTRIBUTING.md](CONTRIBUTING.md) first: the engineering rules there (input hot path, wake recovery, no telemetry) are hard requirements.

# Commands (macOS)
- Build: `swift build` (CI uses `-c release`)
- Core self-test (no Xcode needed): `swift build --product ClicksmithSelfTest && "$(swift build --show-bin-path)/ClicksmithSelfTest"`
- XCTest: `swift test`
- Package the app: `./scripts/build-app.sh --no-anim`
- Live health and CPU check of the installed engine: `./scripts/verify.sh 20` (needs the app installed and the user moving the mouse)

# Windows
- Lives in `windows/` (C#, own README, docs and `MANIFEST.sha256`). It can't be built or tested on this Mac, so say so instead of claiming it works.

# Traps
- `MANIFEST.sha256` lists release file hashes. Local edits make the installer refuse to build unless run with `--dev`. Regenerate the manifest only as part of a release.
- `scripts/install.sh`, `uninstall.sh`, `restore-rival3.sh` and `launchctl` change the user's real system (LaunchAgent, /Applications). Run only when asked.
- Input permissions belong to ClicksmithEngine. The settings app must never touch the input path.
- Signing material (`*.p12`, `*.pem`, `*.key`…) never goes in the repo.
