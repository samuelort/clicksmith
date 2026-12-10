# shellcheck shell=bash
# Build steps shared by build-app.sh and install.sh. Run from the repository root.

# VERSION holds the full version, e.g. 2.0.0 or 2.0.0-rc.2. It is the only place it is set.
CS_FULL_VERSION="$(tr -d ' \n' < VERSION)"
CS_VERSION="${CS_FULL_VERSION%%-*}"                 # 2.0.0 (what macOS calls the short version)
cs__display_version() {
  local mm pre n
  mm="$(echo "$CS_VERSION" | cut -d. -f1-2)"
  pre="${CS_FULL_VERSION#"$CS_VERSION"}"; pre="${pre#-}"
  n="${pre##*.}"
  case "$pre" in
    "") echo "$mm" ;;
    rc.*) echo "$mm RC $n" ;;
    beta.*) echo "$mm Beta $n" ;;
    *) echo "$mm $pre" ;;
  esac
}
CS_DISPLAY_VERSION="$(cs__display_version)"         # 2.0 RC 2
CS_BUILD="${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
CS_SIGN="${SIGN_IDENTITY:--}"
# UNIVERSAL=1 builds for Apple silicon and Intel (needs Xcode, used for releases).
CS_ARCH_FLAGS=()
[ "${UNIVERSAL:-0}" = 1 ] && CS_ARCH_FLAGS=(--arch arm64 --arch x86_64)
CS_APP="build/Clicksmith.app"
CS_ENGINE="$CS_APP/Contents/Library/LoginItems/Clicksmith Engine.app"

# Makes sure the files about to be built are exactly the released ones
# (no changed, missing or extra source files). Skipped with --dev for local edits.
cs_verify_source() {
  [ -f MANIFEST.sha256 ] || { echo "MANIFEST.sha256 is missing — this isn't a release package."; return 1; }
  if ! shasum -a 256 -c --quiet MANIFEST.sha256; then
    echo "Some files differ from the Clicksmith $CS_FULL_VERSION release (listed above)."
    echo "Unzip a fresh copy of the release, or run with --dev if you changed the code yourself."
    return 1
  fi
  awk '{ sub(/^[0-9a-f]+  /, ""); print }' MANIFEST.sha256 | sort > "$UI_TMP/manifest.txt"
  find Sources Tests scripts Package.swift Resources VERSION -type f ! -name .DS_Store | sort > "$UI_TMP/files.txt"
  local extra
  extra="$(comm -13 "$UI_TMP/manifest.txt" "$UI_TMP/files.txt")"
  if [ -n "$extra" ]; then
    echo "Files that aren't part of the release:"
    echo "$extra"
    echo "Unzip a fresh copy of the release, or run with --dev if you added them yourself."
    return 1
  fi
  echo "All $(wc -l < "$UI_TMP/manifest.txt" | tr -d ' ') files match the $CS_FULL_VERSION release"
}

cs_check_toolchain() {
  command -v swift >/dev/null || { echo "Swift not found. Install Command Line Tools: xcode-select --install"; return 1; }
  swift --version || return 1
}

cs__swift_build() { swift build -c release ${CS_ARCH_FLAGS[@]+"${CS_ARCH_FLAGS[@]}"} "$@"; }
cs_compile_tests()  { cs__swift_build --product ClicksmithSelfTest || return 1; }
cs_compile_engine() { cs__swift_build --product ClicksmithEngine || return 1; }
cs_compile_app()    { cs__swift_build --product Clicksmith || return 1; }

cs_bin() { cs__swift_build --show-bin-path; }

cs_selftest() {
  local bin; bin="$(cs_bin)" || return 1
  "$bin/ClicksmithSelfTest" > "$UI_TMP/selftest.txt" 2>&1
  local rc=$?
  cat "$UI_TMP/selftest.txt"
  return $rc
}

cs_assemble() {
  local bin; bin="$(cs_bin)" || return 1
  rm -rf build
  mkdir -p "$CS_APP/Contents/MacOS" "$CS_APP/Contents/Resources" \
           "$CS_ENGINE/Contents/MacOS" "$CS_ENGINE/Contents/Resources" || return 1
  cp "$bin/Clicksmith" "$CS_APP/Contents/MacOS/Clicksmith" || return 1
  cp "$bin/ClicksmithEngine" "$CS_ENGINE/Contents/MacOS/ClicksmithEngine" || return 1
  cs__plist "app.clicksmith.Clicksmith" "Clicksmith" "Clicksmith" > "$CS_APP/Contents/Info.plist"
  cs__plist "app.clicksmith.engine" "Clicksmith Engine" "ClicksmithEngine" > "$CS_ENGINE/Contents/Info.plist"
  plutil -lint "$CS_APP/Contents/Info.plist" "$CS_ENGINE/Contents/Info.plist" || return 1
  cs__engine_agent || return 1
  if [ "${UNIVERSAL:-0}" = 1 ]; then
    lipo -info "$CS_APP/Contents/MacOS/Clicksmith" "$CS_ENGINE/Contents/MacOS/ClicksmithEngine" || return 1
  fi
}

# 2.1: launch agent for SMAppService.agent(plistName:), bundled inside the app so the engine
# appears by name in Login Items and follows the app when it moves. The engine writes its own log.
cs__engine_agent() {
  local dir="$CS_APP/Contents/Library/LaunchAgents"
  mkdir -p "$dir" || return 1
  cat > "$dir/app.clicksmith.engine.plist" <<AGENT
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>app.clicksmith.engine</string>
  <key>BundleProgram</key><string>Contents/Library/LoginItems/Clicksmith Engine.app/Contents/MacOS/ClicksmithEngine</string>
  <key>AssociatedBundleIdentifiers</key><array><string>app.clicksmith.Clicksmith</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>3</integer>
  <key>ProcessType</key><string>Interactive</string>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
</dict></plist>
AGENT
  plutil -lint "$dir/app.clicksmith.engine.plist" || return 1
}

cs__plist() {
cat <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>$1</string>
  <key>CFBundleName</key><string>$2</string>
  <key>CFBundleDisplayName</key><string>$2</string>
  <key>CFBundleExecutable</key><string>$3</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$CS_VERSION</string>
  <key>CFBundleVersion</key><string>$CS_BUILD</string>
  <key>ClicksmithDisplayVersion</key><string>$CS_DISPLAY_VERSION</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIconName</key><string>AppIcon</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>sv</string></array>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSHumanReadableCopyright</key><string>© 2026 Clicksmith contributors. MIT License.</string>
</dict></plist>
PLIST
}

cs_icons() {
  local set="build/AppIcon.iconset"
  rm -rf "$set"
  mkdir -p "$set" || return 1
  cp Resources/AppIcon.iconset/*.png "$set/" || return 1
  iconutil -c icns "$set" -o "$CS_APP/Contents/Resources/AppIcon.icns" || return 1
  cp "$CS_APP/Contents/Resources/AppIcon.icns" "$CS_ENGINE/Contents/Resources/AppIcon.icns" || return 1
  cp Resources/MenuBar*.png Resources/LogoTile.png "$CS_APP/Contents/Resources/" || return 1
  rm -rf "$set"
  cs__layered_icon || return 1
  # Translations (English, Swedish). Plain .lproj folders, so no Xcode is needed.
  cp -R Resources/Localization/*.lproj "$CS_APP/Contents/Resources/" || return 1
  # 3.0: the engine draws the action ring, which names media keys in the user's language.
  cp -R Resources/Localization/*.lproj "$CS_ENGINE/Contents/Resources/" || return 1
}

# macOS 26 layered icon (Liquid Glass) from Resources/AppIcon.icon. Needs actool from Xcode 26;
# with older tools the app keeps the classic AppIcon.icns.
cs__layered_icon() {
  local out="build/icon-car"
  if ! xcrun --find actool >/dev/null 2>&1; then
    echo "actool not found (Command Line Tools only): using the classic icon"
    return 0
  fi
  rm -rf "$out"; mkdir -p "$out"
  if xcrun actool Resources/AppIcon.icon --compile "$out" --app-icon AppIcon \
       --platform macosx --target-device mac --minimum-deployment-target 13.0 \
       --output-partial-info-plist "$out/partial.plist" \
       --errors --warnings --notices --output-format human-readable-text \
     && [ -f "$out/Assets.car" ]; then
    cp "$out/Assets.car" "$CS_APP/Contents/Resources/Assets.car" || return 1
    cp "$out/Assets.car" "$CS_ENGINE/Contents/Resources/Assets.car" || return 1
    echo "Layered icon compiled"
  else
    echo "actool could not compile AppIcon.icon (needs Xcode 26): using the classic icon"
  fi
  rm -rf "$out"
}

cs_sign() {
  local ts=()
  [ "$CS_SIGN" != "-" ] && ts=(--timestamp)
  codesign --force --options runtime ${ts[@]+"${ts[@]}"} --sign "$CS_SIGN" --identifier app.clicksmith.engine "$CS_ENGINE" || return 1
  codesign --force --options runtime ${ts[@]+"${ts[@]}"} --sign "$CS_SIGN" --identifier app.clicksmith.Clicksmith "$CS_APP" || return 1
  codesign --verify --deep --strict "$CS_APP" || return 1
}

cs_build_all() {
  ui_step "Checking the build tools"    cs_check_toolchain
  ui_step "Building the self-tests"     cs_compile_tests
  ui_step "Building the input engine"   cs_compile_engine
  ui_step "Building the settings app"   cs_compile_app
  ui_step "Running the self-tests"      cs_selftest
  ui_note "$(tail -n 1 "$UI_TMP/selftest.txt" 2>/dev/null)"
  ui_step "Assembling the app bundle"   cs_assemble
  ui_step "Adding icons and languages"  cs_icons
  ui_step "Signing the app"             cs_sign
}
CS_BUILD_STEPS=8
