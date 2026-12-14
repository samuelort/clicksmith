#!/usr/bin/env python3
"""Adds a release to Clicksmith's Sparkle appcast (the update feed the Mac app reads).

The release workflow runs this after publishing a release and commits the result to the
"appcast" branch, which the app reads through raw.githubusercontent.com (SUFeedURL).

    python3 scripts/appcast.py appcast.xml --build 412 --version 3.0.0-beta.2 \
        --display "3.0 Beta 2" --url https://github.com/.../Clicksmith-3.0.0-beta.2.dmg \
        --length 12345678 --signature BASE64 --notes notes.md

Pre-releases (a "-" in --version) go on the "beta" channel, which only apps with
"Include beta versions" switched on see. An item with the same build number is replaced,
so re-running a release is safe. The newest 30 items are kept.
"""
import argparse
import email.utils
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
DC = "http://purl.org/dc/elements/1.1/"
ET.register_namespace("sparkle", SPARKLE)
ET.register_namespace("dc", DC)
KEEP = 30


def s(tag):
    return f"{{{SPARKLE}}}{tag}"


def new_feed():
    rss = ET.Element("rss", {"version": "2.0"})
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = "Clicksmith"
    ET.SubElement(channel, "link").text = "https://github.com/samuelort/clicksmith"
    ET.SubElement(channel, "description").text = "Updates for Clicksmith for Mac"
    ET.SubElement(channel, "language").text = "en"
    return ET.ElementTree(rss)


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("appcast", type=Path)
    p.add_argument("--build", required=True, help="CFBundleVersion of the release (Sparkle compares this)")
    p.add_argument("--version", required=True, help="the VERSION file, e.g. 3.0.0-beta.2")
    p.add_argument("--display", required=True, help='shown to people, e.g. "3.0 Beta 2"')
    p.add_argument("--url", required=True)
    p.add_argument("--length", required=True, type=int)
    p.add_argument("--signature", required=True, help="sparkle:edSignature from sign_update")
    p.add_argument("--notes", type=Path, help="release notes in Markdown")
    p.add_argument("--release-page", help="link shown under the notes")
    p.add_argument("--minimum-system", default="13.0")
    p.add_argument("--date", help="RFC 822 date (default: now)")
    a = p.parse_args(argv)

    if not a.build.isdigit():
        sys.exit(f"--build must be a number, got {a.build!r}")
    if not a.url.startswith("https://"):
        sys.exit("--url must be https")

    tree = ET.parse(a.appcast) if a.appcast.exists() and a.appcast.stat().st_size else new_feed()
    channel = tree.getroot().find("channel")
    if channel is None:
        sys.exit(f"{a.appcast} has no <channel>")

    for old in channel.findall("item"):
        if old.findtext(s("version")) == a.build:
            channel.remove(old)

    item = ET.Element("item")
    ET.SubElement(item, "title").text = f"Clicksmith {a.display}"
    ET.SubElement(item, "pubDate").text = a.date or email.utils.formatdate(usegmt=True)
    ET.SubElement(item, s("version")).text = a.build
    ET.SubElement(item, s("shortVersionString")).text = a.display
    ET.SubElement(item, s("minimumSystemVersion")).text = a.minimum_system
    if "-" in a.version:
        ET.SubElement(item, s("channel")).text = "beta"
    if a.release_page:
        ET.SubElement(item, "link").text = a.release_page
    if a.notes and a.notes.exists():
        notes = a.notes.read_text(encoding="utf-8").strip()
        if notes:
            desc = ET.SubElement(item, "description", {s("format"): "markdown"})
            desc.text = notes
    ET.SubElement(item, "enclosure", {
        "url": a.url,
        "length": str(a.length),
        "type": "application/octet-stream",
        s("edSignature"): a.signature,
    })

    # Newest first: insert before the first existing item.
    items = channel.findall("item")
    index = list(channel).index(items[0]) if items else len(channel)
    channel.insert(index, item)
    for extra in channel.findall("item")[KEEP:]:
        channel.remove(extra)

    ET.indent(tree, space="  ")
    a.appcast.parent.mkdir(parents=True, exist_ok=True)
    tree.write(a.appcast, encoding="utf-8", xml_declaration=True)
    print(f"{a.appcast}: {a.display} (build {a.build}{', beta channel' if '-' in a.version else ''}), "
          f"{len(channel.findall('item'))} items")


if __name__ == "__main__":
    main()
