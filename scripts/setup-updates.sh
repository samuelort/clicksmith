#!/bin/bash
# One-time setup for in-app updates. Run it on your own Mac, from the repository:
#
#   ./scripts/setup-updates.sh
#
# It makes the two keys that releases need and never prints a private key:
#   1. An EdDSA key pair (Sparkle). The private half stays in your login keychain and goes to the
#      SPARKLE_PRIVATE_KEY repository secret; the public half is written to
#      Resources/Updates/sparkle-public-key.txt and built into the app. Every update must be signed
#      with it, or the app refuses to install it.
#   2. A self-signed code signing certificate, "Clicksmith Release Signing". Releases are signed with
#      it instead of ad-hoc, so the signature stays the same from version to version and macOS keeps
#      the engine's Input Monitoring and Accessibility permissions across updates. (Gatekeeper still
#      treats it like an unknown developer on the first install; only Apple's Developer ID avoids that.)
#
# With the GitHub CLI (gh) signed in, the secrets are set for you. Otherwise the script tells you
# where the files are and which secret each one goes into.
#
# Run it once. On a new Mac you don't need it for releases; see docs/RELEASING.md.
# Back up both keys (the script offers a folder for it). If they are lost, installed copies can't
# verify new updates any more and everyone has to download the next version by hand once.
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH"   # Apple's openssl (LibreSSL), whose .p12 files macOS can import
cd "$(dirname "$0")/.."

SPARKLE_VERSION="2.11.0"
SPARKLE_SHA256="34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e"
ACCOUNT="clicksmith"
CERT_NAME="Clicksmith Release Signing"
KEY_FILE="Resources/Updates/sparkle-public-key.txt"
REPO="samuelort/clicksmith"

[ "$(uname)" = Darwin ] || { echo "Run this on a Mac."; exit 1; }

# A new certificate means a new signature, and macOS would ask for permissions once more. So an
# existing one is only replaced on request.
REPLACE_CERT=0
[ "${1:-}" = "--replace-certificate" ] && REPLACE_CERT=1
HAVE_GH=0
command -v gh >/dev/null && gh auth status >/dev/null 2>&1 && HAVE_GH=1
if [ $HAVE_GH = 1 ] && [ $REPLACE_CERT = 0 ] && gh secret list --repo "$REPO" | grep -q '^MACOS_CERTIFICATE_P12'; then
  echo "The repository already has a signing certificate. Keeping it (pass --replace-certificate to make a new one)."
  MAKE_CERT=0
else
  MAKE_CERT=1
fi

WORK="$(mktemp -d)"
chmod 700 "$WORK"
trap 'rm -rf "$WORK"' EXIT

echo "→ Downloading Sparkle $SPARKLE_VERSION tools"
TOOLS="$HOME/Library/Caches/Clicksmith/Sparkle-$SPARKLE_VERSION"
if [ ! -x "$TOOLS/bin/generate_keys" ]; then
  curl -sSfL -o "$WORK/sparkle.tar.xz" \
    "https://github.com/sparkle-project/Sparkle/releases/download/$SPARKLE_VERSION/Sparkle-$SPARKLE_VERSION.tar.xz"
  echo "$SPARKLE_SHA256  $WORK/sparkle.tar.xz" | shasum -a 256 -c --quiet
  mkdir -p "$TOOLS"
  tar -xJf "$WORK/sparkle.tar.xz" -C "$TOOLS" ./bin
fi

echo "→ Update signing key (EdDSA)"
# The repository already names a key: never make a second one (installed copies would refuse
# every update signed with it). On a new Mac, import the backed-up key first; see docs/RELEASING.md.
EXISTING="$(tr -d ' \n\r' < "$KEY_FILE" 2>/dev/null || true)"
IN_KEYCHAIN="$("$TOOLS/bin/generate_keys" --account "$ACCOUNT" -p 2>/dev/null | tr -d ' \n' || true)"
if [ -n "$EXISTING" ] && [ "$IN_KEYCHAIN" != "$EXISTING" ]; then
  echo "This Mac's keychain doesn't hold the update key the app is built with ($EXISTING)."
  echo "Releases don't need it here (GitHub keeps it as a secret). To have it on this Mac anyway, import the backup:"
  echo "  \"$TOOLS/bin/generate_keys\" --account $ACCOUNT -f \"<backup folder>/sparkle-private-key.txt\""
  echo "and run this script again. Nothing was changed."
  exit 1
fi
# Creates the key the first time; later runs print the existing one.
"$TOOLS/bin/generate_keys" --account "$ACCOUNT" >/dev/null
PUBLIC="$("$TOOLS/bin/generate_keys" --account "$ACCOUNT" -p | tr -d ' \n')"
[ -n "$PUBLIC" ] || { echo "Could not read the public key from the keychain."; exit 1; }
mkdir -p "$(dirname "$KEY_FILE")"
echo "$PUBLIC" > "$KEY_FILE"
"$TOOLS/bin/generate_keys" --account "$ACCOUNT" -x "$WORK/sparkle-private-key.txt" >/dev/null
echo "  public key: $PUBLIC (written to $KEY_FILE)"

if [ $MAKE_CERT = 1 ]; then
  echo "→ Code signing certificate ($CERT_NAME)"
  P12_PASSWORD="$(openssl rand -base64 24)"
  printf '%s\n' "[req]" "distinguished_name = dn" "x509_extensions = ext" "prompt = no" \
    "[dn]" "CN = $CERT_NAME" \
    "[ext]" "basicConstraints = critical, CA:false" "keyUsage = critical, digitalSignature" \
    "extendedKeyUsage = critical, codeSigning" "subjectKeyIdentifier = hash" > "$WORK/cert.cnf"
  openssl req -x509 -newkey rsa:3072 -sha256 -days 7300 -nodes -config "$WORK/cert.cnf" \
    -keyout "$WORK/cert.key" -out "$WORK/cert.pem" 2>/dev/null
  openssl pkcs12 -export -name "$CERT_NAME" -inkey "$WORK/cert.key" -in "$WORK/cert.pem" \
    -out "$WORK/cert.p12" -passout "pass:$P12_PASSWORD"
  # Check that macOS can read it before it goes anywhere.
  security create-keychain -p test "$WORK/check.keychain-db" >/dev/null
  security import "$WORK/cert.p12" -k "$WORK/check.keychain-db" -P "$P12_PASSWORD" -T /usr/bin/codesign >/dev/null
  security delete-keychain "$WORK/check.keychain-db"
  echo "  valid until $(openssl x509 -in "$WORK/cert.pem" -noout -enddate | cut -d= -f2)"
fi

BACKUP="$HOME/Documents/Clicksmith release keys $(date +%Y-%m-%d)"
mkdir -p "$BACKUP"
chmod 700 "$BACKUP"
if [ $MAKE_CERT = 1 ]; then
  cp "$WORK/cert.p12" "$BACKUP/Clicksmith Release Signing.p12"
  echo "$P12_PASSWORD" > "$BACKUP/p12-password.txt"
fi
cp "$WORK/sparkle-private-key.txt" "$BACKUP/sparkle-private-key.txt"
cat > "$BACKUP/README.txt" <<README
Clicksmith release keys, made $(date). Keep a copy somewhere safe (a password manager), then delete this folder.

  Clicksmith Release Signing.p12   code signing certificate  → secret MACOS_CERTIFICATE_P12 (base64 of the file)
  p12-password.txt                 its password              → secret MACOS_CERTIFICATE_PASSWORD
  sparkle-private-key.txt          update signing key        → secret SPARKLE_PRIVATE_KEY (file contents)
  "$CERT_NAME"                     → secret MACOS_SIGN_IDENTITY (just this text)

Public update key (already in $KEY_FILE): $PUBLIC
To move the update key to another Mac: generate_keys --account $ACCOUNT -f sparkle-private-key.txt
README
chmod 600 "$BACKUP"/*

if [ $HAVE_GH = 1 ]; then
  echo "→ Setting repository secrets on $REPO with gh"
  if [ $MAKE_CERT = 1 ]; then
    base64 < "$WORK/cert.p12" | gh secret set MACOS_CERTIFICATE_P12 --repo "$REPO"
    printf '%s' "$P12_PASSWORD" | gh secret set MACOS_CERTIFICATE_PASSWORD --repo "$REPO"
    printf '%s' "$CERT_NAME" | gh secret set MACOS_SIGN_IDENTITY --repo "$REPO"
  fi
  gh secret set SPARKLE_PRIVATE_KEY --repo "$REPO" < "$WORK/sparkle-private-key.txt"
  echo "  done"
else
  echo "→ gh isn't installed or signed in, so add the secrets by hand:"
  echo "  open https://github.com/$REPO/settings/secrets/actions and follow README.txt in"
  echo "  $BACKUP"
  open "$BACKUP" 2>/dev/null || true
fi

./scripts/update-manifest.sh >/dev/null
echo
echo "✅ Done. Commit and push $KEY_FILE and MANIFEST.sha256 (or send the public key above to Claude),"
echo "   then back up and delete: $BACKUP"
