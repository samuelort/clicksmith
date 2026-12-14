#!/bin/bash
# Packages build/Clicksmith.app into build/Clicksmith-<version>.dmg: a styled window with the
# app, an arrow and an Applications shortcut.
#   ./scripts/make-dmg.sh            uses the existing build
#   ./scripts/make-dmg.sh --build    builds first
# The styled layout needs dmgbuild (pip3 install dmgbuild); without it a plain DMG is made.
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH:$HOME/.local/bin"
# pip3 install --user puts dmgbuild in ~/Library/Python/<version>/bin, which is rarely on PATH.
for d in "$HOME"/Library/Python/*/bin; do [ -d "$d" ] && PATH="$PATH:$d"; done
cd "$(dirname "$0")/.."
[ "${1:-}" = "--build" ] && ./scripts/build-app.sh --no-anim

source scripts/lib/build-steps.sh
APP="build/Clicksmith.app"
[ -d "$APP" ] || { echo "❌ $APP not found. Run ./scripts/build-app.sh first."; exit 1; }

DMG="build/Clicksmith-$CS_FULL_VERSION.dmg"
VOLUME="Clicksmith $CS_DISPLAY_VERSION"
SIGNED="$(codesign -dvv "$APP" 2>&1 | sed -n 's/^Authority=//p' | head -n 1)"
codesign -dv "$APP" 2>&1 | grep -q "Signature=adhoc" && SIGNED="ad-hoc"
rm -f "$DMG"

if command -v dmgbuild >/dev/null; then
  # Retina background: one TIFF holding the 1x and 2x images.
  BG="build/dmg-background.tiff"
  tiffutil -cathidpicheck scripts/dmg/background.png scripts/dmg/background@2x.png -out "$BG" >/dev/null
  dmgbuild -s scripts/dmg/settings.py \
    -D app="$APP" -D background="$BG" -D icon="$APP/Contents/Resources/AppIcon.icns" \
    "$VOLUME" "$DMG"
  rm -f "$BG"
else
  echo "dmgbuild not found: making a plain DMG (pip3 install dmgbuild for the styled window)."
  STAGE="$(mktemp -d)/Clicksmith"
  mkdir -p "$STAGE"
  ditto "$APP" "$STAGE/Clicksmith.app"
  ln -s /Applications "$STAGE/Applications"
  hdiutil create -volname "$VOLUME" -srcfolder "$STAGE" -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$DMG" >/dev/null
  rm -rf "$(dirname "$STAGE")"
fi

# Only an Apple certificate on the DMG helps Gatekeeper; the app inside carries its own signature.
case "${SIGN_IDENTITY:-}" in
  "Developer ID"*) codesign --force --sign "$SIGN_IDENTITY" --timestamp "$DMG" ;;
esac
hdiutil verify "$DMG" >/dev/null
echo "✅ $DMG ($(du -h "$DMG" | cut -f1), $SIGNED)"
