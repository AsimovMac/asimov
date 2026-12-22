#!/usr/bin/env bash
#
# release-notes.sh — Print the CHANGELOG.md section of one version.
#
# A release page shows every newline as a line break, so lines that are wrapped
# in the changelog are joined here.
#
# Usage: scripts/release-notes.sh X.Y.Z [changelog]

set -euo pipefail

VERSION="${1:?usage: release-notes.sh X.Y.Z [changelog]}"
CHANGELOG="${2:-$(cd "$(dirname "$0")/.." && pwd)/CHANGELOG.md}"

awk -v heading="## [$VERSION]" '
function flush() { if (pending) print buf; pending = 0 }

index($0, heading) == 1 { found = 1; next }
!found { next }
!code && /^## / { exit }

/^[[:space:]]*```/ { flush(); code = !code; print; next }
code || /^[[:space:]]*$/ || /^[#|>]/ { flush(); print; next }

# A new list item, or the first line of a paragraph, starts a new line.
!pending || /^[[:space:]]*([-*+]|[0-9]+\.) / { flush(); buf = $0; pending = 1; next }
{ sub(/^[[:space:]]+/, ""); buf = buf " " $0 }

END { flush() }
' "$CHANGELOG"
