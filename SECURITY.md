# Security policy

Clicksmith is local-only and has no telemetry. The one network feature is the in-app update check (Sparkle 2) in the settings app, described below; the engine never uses the network.

## Design boundaries

- Only **Clicksmith Engine** holds Input Monitoring and Accessibility. The settings app holds neither.
- No IPC command can trigger an action; every action starts with a physical mouse press.
- **Open app** accepts a bundle identifier only (no paths, URLs or arguments) and only launches apps installed under /Applications, ~/Applications or the system app folders.
- **Type text** is limited to 500 characters without control characters and is skipped while a password field (secure input) is active.
- Blocking left/right click is off by default. When allowed, the ⌃⌥⌘⎋ emergency pause is forced on.
- Button blocking disappears if the engine stops or crashes.
- Configuration and IPC files are read only if they are regular files owned by you and not writable by others; the settings folder is 0700, files are 0600.
- The source installer checks every file against `MANIFEST.sha256` and rejects extra files before building. This catches accidental or partial changes; it is not a signature, because the manifest ships in the same repository.

## Updates

- The settings app reads `appcast.xml` from this repository's `appcast` branch: daily if you allow automatic checks (macOS asks on the second launch), otherwise only when you choose **Check for Updates…**. System profiling is off, so no details about your Mac are sent.
- Every update DMG is signed with the project's EdDSA key; the app checks that signature against the public key built into it before it extracts anything, and refuses updates that fail.
- Betas reach only people who switch on **Include beta versions** (on by default when you already run a beta).
- After an update the app restarts the engine so the new build runs. macOS keeps the engine's permissions when releases are signed with a stable certificate (Developer ID, or the project's own "Clicksmith Release Signing" certificate); ad-hoc releases make it ask again.

## Known limits

- A program already running as you can edit your files, including Clicksmith's configuration. It still cannot trigger actions without a button press or lock you out.
- Text snippets are stored unencrypted. Don't store passwords in them.
- Ad-hoc signed builds (local builds, and releases made before a signing certificate is set up) make macOS ask for permissions again after each update. Releases signed with the same certificate every time, Developer ID or the project's own, keep them.
- The manifest detects changed or extra files in a source download; it does not replace downloading from a trusted place.

## Safe use and limitations

Clicksmith can change mouse-button behaviour and generate keyboard input. Test new mappings in a non-critical application before relying on them. Keep an independent way to disable the app or stop its input engine.

Use the software only on devices and systems where you have authorization. Do not use it for covert monitoring, unauthorized automation, or interference with another user's system.

Do not store passwords, authentication codes, or other secrets in text snippets. Treat exported configurations and diagnostic reports as potentially sensitive and review them before sharing.

The project is experimental. Device support, operating-system compatibility, and recovery behaviour must be verified for the specific release and environment. Documentation and planned features are not evidence of completed testing.

See [Disclaimer](DISCLAIMER.md) and the repository's [License](LICENSE).

## Reporting a vulnerability

Do not post credentials, private configuration files, or exploit details in a public issue. If this repository has GitHub private vulnerability reporting enabled, use the Security tab to report privately. Otherwise, ask the maintainer to provide a private reporting channel before sharing sensitive details.

No response time, security maintenance period, or remediation deadline is guaranteed unless explicitly published by the maintainer.
