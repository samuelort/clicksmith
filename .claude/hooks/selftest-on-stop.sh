#!/bin/sh
# Stop: if Swift sources changed, the core self-test must pass before Claude finishes.
jq -e '.stop_hook_active == true' >/dev/null && exit 0   # don't loop
changed=$( { git diff --name-only HEAD; git ls-files --others --exclude-standard; } | grep -E '^(Sources|Tests)/.*\.swift$|^Package\.swift$' )
[ -n "$changed" ] || exit 0
log=$(mktemp)
if swift build --product ClicksmithSelfTest >"$log" 2>&1 && "$(swift build --show-bin-path)/ClicksmithSelfTest" >>"$log" 2>&1; then
  rm -f "$log"; exit 0
fi
{ grep -E "error:|FAIL|✗" "$log" | grep -v "swift-frontend" | tail -25 || tail -25 "$log"; } 1>&2; rm -f "$log"; exit 2
