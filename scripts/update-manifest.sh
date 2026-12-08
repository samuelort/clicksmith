#!/bin/bash
# Rewrites MANIFEST.sha256 for the files the source installer checks. Run before tagging a release.
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
cd "$(dirname "$0")/.."
find Sources Tests scripts Package.swift Resources VERSION -type f ! -name .DS_Store | LC_ALL=C sort \
  | while IFS= read -r f; do shasum -a 256 "$f"; done > MANIFEST.sha256
echo "MANIFEST.sha256: $(wc -l < MANIFEST.sha256 | tr -d ' ') files"
