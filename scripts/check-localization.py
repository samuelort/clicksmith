#!/usr/bin/env python3
"""Lists UI strings in the settings app that have no Swedish translation.

    python3 scripts/check-localization.py            report missing and unused keys
    python3 scripts/check-localization.py --keys     print every key found in the code

Keys are the English text. Interpolations become %@ (the code only interpolates strings
into localized text; see Sources/Clicksmith/Localization.swift). Literals that are not UI
text (SF Symbol names, log lines, identifiers) are skipped by the rules below.
Exit code 1 when a key is missing, so it can run in CI.
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCES = sorted((ROOT / "Sources/Clicksmith").rglob("*.swift"))
STRINGS = ROOT / "Resources/Localization/sv.lproj/Localizable.strings"
# English strings that reach the UI from ClicksmithCore or the engine through loc(_:).
EXTRA = ROOT / "Resources/Localization/core-keys.txt"

# Files with no UI text of their own (EngineController's messages are translated where shown;
# MouseHardware's report is English on purpose, its two notification strings are in core-keys.txt).
SKIP_FILES = {"AppLog.swift", "EngineController.swift", "MouseHardware.swift", "BluetoothBattery.swift"}
SKIP_LINE = re.compile(r"AppLog\.(step|write)|EngineLog|systemName:|systemSymbolName|NSImage\(named|URL\(string|"
                       r"forKey|identifier|Text\(verbatim|setFrameAutosaveName|nameFieldStringValue|"
                       r"DispatchQueue\(label|fatalError|^\s*//|infoDictionaryKey|NSNotification\.Name")
SKIP_TEXT = re.compile(r"^[a-z0-9.:\-_/]*$|^[^A-Za-z]*$|^(x-apple|https?:|com\.apple|app\.clicksmith|Contents/|Library/)")
# Literals that are matched or built on, not shown as they are.
IGNORE = {"Bluetooth Low Energy", "SPI", "FIFO", "/Applications", "Clicksmith.app", "Key ", "fn ", "Q", "W",
          "Button ", "Extra Button (byte ", ", bit ", "Text is longer than ", "Rival 3 Wireless Gen 2",
          "%@ ms", "%.1f s", "%.1f µs / %.1f µs", "0x%04X", "0x%02X", "CFBundleDisplayName", "CFBundleName", "MenuBarActive", "MenuBarPaused", "MenuBarStopped", "LogoTile",
          "Clicksmith", "Bluetooth", "macOS", "Intel", "Apple Silicon",
          "UpdatesIncludeBetas", "SUPublicEDKey", "SUFeedURL"}


def literals(line):
    """Yields string literals on a line, with \\(...) interpolations replaced by %@."""
    i = 0
    while i < len(line):
        if line[i] != '"':
            i += 1
            continue
        j, out, depth = i + 1, [], 0
        while j < len(line):
            c = line[j]
            if c == "\\" and j + 1 < len(line) and line[j + 1] == "(":
                depth, j = 1, j + 2
                while j < len(line) and depth:
                    if line[j] == "(":
                        depth += 1
                    elif line[j] == ")":
                        depth -= 1
                    j += 1
                out.append("%@")
                continue
            if c == "\\" and j + 1 < len(line):
                out.append({"n": "\n", "t": "\t", '"': '"', "\\": "\\"}.get(line[j + 1], line[j + 1]))
                j += 2
                continue
            if c == '"':
                break
            out.append(c)
            j += 1
        yield "".join(out)
        i = j + 1


def code_keys():
    keys = {}
    for path in SOURCES:
        if path.name in SKIP_FILES:
            continue
        for n, line in enumerate(path.read_text().splitlines(), 1):
            if SKIP_LINE.search(line):
                continue
            for text in literals(line):
                explicit = f'localized: "{text}"' in line
                if not explicit and (not text.strip() or SKIP_TEXT.match(text) or text in IGNORE):
                    continue
                keys.setdefault(text, f"{path.relative_to(ROOT)}:{n}")
    if EXTRA.exists():
        for line in EXTRA.read_text().splitlines():
            if line.strip() and not line.startswith("#"):
                keys.setdefault(line.replace("\\n", "\n"), str(EXTRA.relative_to(ROOT)))
    return keys


def strings_keys(path):
    text = path.read_text(encoding="utf-8")
    found = {}
    for m in re.finditer(r'^"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)";', text, re.M):
        unescape = lambda s: s.replace('\\"', '"').replace("\\n", "\n").replace("\\\\", "\\")
        found[unescape(m.group(1))] = unescape(m.group(2))
    return found


def main():
    keys = code_keys()
    if "--keys" in sys.argv:
        for k, where in keys.items():
            print(f"{where}\t{k!r}")
        return 0
    translated = strings_keys(STRINGS)
    missing = [k for k in keys if k not in translated]
    unused = [k for k in translated if k not in keys]
    bad = [k for k, v in translated.items() if k.count("%@") != v.count("%@")]
    for k in missing:
        print(f"missing: {keys[k]}  {k!r}")
    for k in bad:
        print(f"placeholder count differs: {k!r}")
    for k in unused:
        print(f"unused (ok to delete): {k!r}")
    print(f"{len(keys)} keys, {len(missing)} missing, {len(bad)} with wrong placeholders, {len(unused)} unused")
    return 1 if missing or bad else 0


if __name__ == "__main__":
    sys.exit(main())
