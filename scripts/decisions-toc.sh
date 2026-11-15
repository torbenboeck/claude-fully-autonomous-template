#!/usr/bin/env bash
# Prints the numbered design decisions as a markdown list, read from the file that owns them.
# The README never states how many there are; run this when you need the list.
set -euo pipefail
f="$(dirname "$0")/../docs/design-decisions.md"
grep -E '^## D-[0-9]+' "$f" | sed -E 's/^## (D-[0-9]+) — (.*)$/- `\1` \2/'
