# Update key

`sparkle-public-key.txt` holds the public half of the EdDSA key that signs every Clicksmith update.
The build script copies it into the app's Info.plist (`SUPublicEDKey`); without it the app is built
with in-app updates switched off.

Make it once with `./scripts/setup-updates.sh`, which keeps the private half in your login keychain
and sets the release secrets. Never change this key: installed copies only accept updates signed
with the key they were built with.

Releasing, a new Mac, backups and recovery: see `docs/RELEASING.md`.
