#!/usr/bin/env bash
# Copies the shared Ivynote Markdown rendering spec from a sibling ivynote checkout
# into spec/render/ (leaving out tools/) and regenerates RenderTokens.swift.
#
# Usage: scripts/sync-render-spec.sh [path/to/ivynote/client/spec/render]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${1:-$ROOT/../ivynote/client/spec/render}"
DST="$ROOT/spec/render"

if [ ! -f "$SRC/tokens.json" ] || [ ! -d "$SRC/fixtures" ]; then
    echo "error: spec not found at $SRC" >&2
    echo "usage: $0 [path/to/ivynote/client/spec/render]" >&2
    exit 1
fi

mkdir -p "$DST"
cp "$SRC/README.md" "$DST/README.md"
cp "$SRC/tokens.json" "$DST/tokens.json"

rm -rf "$DST/fixtures" "$DST/reference"
cp -R "$SRC/fixtures" "$DST/fixtures"
if [ -d "$SRC/reference" ]; then
    cp -R "$SRC/reference" "$DST/reference"
fi

python3 "$ROOT/scripts/gen-render-tokens.py"
echo "render spec synced from $SRC"
