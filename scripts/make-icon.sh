#!/bin/bash
# Build AppIcon.icns from packaging/AppIcon-1024.png. Requires macOS iconutil.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-"$ROOT/dist/AppIcon.icns"}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

ICONSET="$TMP/AppIcon.iconset"
python3 "$ROOT/scripts/prepare_icon.py" --write-iconset "$ICONSET"

mkdir -p "$(dirname "$OUT")"
iconutil -c icns "$ICONSET" -o "$OUT"
echo "Wrote $OUT"
