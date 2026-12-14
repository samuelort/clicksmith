# Releasing Clicksmith for Mac

Releases are built entirely by GitHub Actions. **No Mac is needed to ship a version**, so switching
computers changes nothing for releases or for in-app updates.

## Ship a version

1. Bump `VERSION` (for example `3.0.0-beta.4` or `3.0.0`), add a `## <version>` section at the top of
   `docs/CHANGELOG.md`, and run `./scripts/update-manifest.sh`. Merge to `main`.
2. On GitHub: **Releases › Draft a new release**, tag `v<VERSION>` on `main`, **Publish release**.
3. The **Release** workflow builds the universal DMG, signs it with the certificate, signs the update
   with the EdDSA key, uploads the DMG and adds it to `appcast.xml` on the `appcast` branch.
   Installed copies find it under **Check for Updates…** (betas only for people who include betas).

The workflow stops with a clear error if the key file and the secrets don't match up.

## What releases depend on

| Where | What | Needed for |
| --- | --- | --- |
| Repo: `Resources/Updates/sparkle-public-key.txt` | public update key | built into every app; never change it |
| Secret `SPARKLE_PRIVATE_KEY` | private update key | signing each update |
| Secrets `MACOS_CERTIFICATE_P12`, `MACOS_CERTIFICATE_PASSWORD`, `MACOS_SIGN_IDENTITY` | "Clicksmith Release Signing" certificate | the same signature every release, so macOS keeps the engine's permissions |
| Your password manager | the backup folder `setup-updates.sh` wrote (`Clicksmith Release Signing.p12`, `p12-password.txt`, `sparkle-private-key.txt`) | recovering if a secret is lost |

GitHub secrets can't be read back, only replaced, so the backup is the only copy you can get at.

## New Mac

- **Using Clicksmith:** download the latest DMG from Releases, drag it to Applications, grant the two
  permissions. Your mappings are in `~/Library/Application Support/Clicksmith`; copy that folder
  (or use Settings › General › Export / Import) to bring them along. Updates then work as usual.
- **Releasing:** nothing to set up. You only need the repository and a browser.
- **Don't run `setup-updates.sh` on the new Mac** to "set things up": it isn't needed, and it refuses
  to make a second key anyway. If you ever want the update key in the new Mac's keychain (only to
  re-set the secret by hand), import the backup:
  `~/Library/Caches/Clicksmith/Sparkle-2.11.0/bin/generate_keys --account clicksmith -f sparkle-private-key.txt`
  (run `setup-updates.sh` once first if that folder doesn't exist; it downloads the tools, then stops).

## If a secret is lost or overwritten

Restore it from the backup at **Settings › Secrets and variables › Actions** in the repository:

- `SPARKLE_PRIVATE_KEY`: the contents of `sparkle-private-key.txt`
- `MACOS_CERTIFICATE_P12`: `base64 -i "Clicksmith Release Signing.p12" | pbcopy`, then paste
- `MACOS_CERTIFICATE_PASSWORD`: the contents of `p12-password.txt`
- `MACOS_SIGN_IDENTITY`: `Clicksmith Release Signing`

## If the update key is gone for good

Installed copies only accept updates signed with the key they were built with, so:

1. Run `./scripts/setup-updates.sh` after deleting `Resources/Updates/sparkle-public-key.txt`. It
   makes a new key, sets the secret and writes the new public key; commit it.
2. Release a new version and tell people to download it by hand once. After that, updates work again.

## If the certificate is gone for good

Updates keep working (they're checked with the EdDSA key). Run
`./scripts/setup-updates.sh --replace-certificate`; the next release asks for the engine's
permissions once more, then they stick again.

## Apple Developer ID later

Put the Developer ID certificate in the same three `MACOS_*` secrets and add the three `NOTARY_*`
secrets (see `.github/workflows/release.yml`). Releases are then notarized and Gatekeeper stops asking.
Keep the EdDSA key as it is. The switch asks for permissions one more time.
