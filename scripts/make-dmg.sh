#!/bin/bash
# Build a compressed drag-install disk image.
# Finder writes the icon view, window size, background, and icon positions
# into .DS_Store. The extra docs stay in the image, with the hidden flag set,
# so the window shows the app and the Applications shortcut.
set -euo pipefail

export LANG="${LANG:-en_US.UTF-8}"
export LC_ALL="${LC_ALL:-en_US.UTF-8}"

if [[ $# -ne 2 ]]; then
  echo "usage: make-dmg.sh <app> <output.dmg>" >&2
  exit 2
fi

APP="$1"
DMG_OUT="$2"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LAYOUT="$ROOT/packaging/dmg-layout.env"
# shellcheck disable=SC1090
source "$LAYOUT"

for value in "$WIN_X" "$WIN_Y" "$WIN_W" "$WIN_H" "$ICON_SIZE" "$TEXT_SIZE" "$APP_X" "$APP_Y" "$APPS_X" "$APPS_Y" "$BACKGROUND_SCALE"; do
  if [[ ! "$value" =~ ^[0-9]+$ ]]; then
    echo "dmg layout value is not an integer: $value" >&2
    exit 1
  fi
done

if [[ ! -d "$APP/Contents/MacOS" ]]; then
  echo "not an app bundle: $APP" >&2
  exit 1
fi

PNG="$(dirname "$DMG_OUT")/dmg-background.png"
RENDER="$(mktemp /tmp/render-dmg-background.XXXXXX)"
RW_BASE="$(mktemp /tmp/personal-tools-rw.XXXXXX)"
rm -f "$RW_BASE"
RW_DMG="${RW_BASE}.dmg"
APPLESCRIPT_TMP="$(mktemp /tmp/personal-tools-dmg.XXXXXX)"
SOURCE_DIR=""
MOUNT_DIR=""

cleanup() {
  if [[ -n "${MOUNT_DIR}" ]]; then
    hdiutil detach "$MOUNT_DIR" >/dev/null 2>&1 || hdiutil detach -force "$MOUNT_DIR" >/dev/null 2>&1 || true
    MOUNT_DIR=""
  fi
  rm -f "$RENDER" "$RW_DMG" "$APPLESCRIPT_TMP"
  if [[ -n "${SOURCE_DIR}" ]]; then
    rm -rf "$SOURCE_DIR"
  fi
}
trap cleanup EXIT

echo "Rendering DMG background"
xcrun swiftc -O -o "$RENDER" "$ROOT/scripts/render_dmg_background.swift"
"$RENDER" "$PNG" "$WIN_W" "$WIN_H" "$BACKGROUND_SCALE" "$APP_X" "$APP_Y" "$APPS_X" "$ICON_SIZE"
rm -f "$RENDER"
RENDER=""
python3 "$ROOT/scripts/check-dmg-layout.py" --set-png-dpi "$PNG" 144
PIXEL_W="$(sips -g pixelWidth "$PNG" | awk '/pixelWidth/ { print $2 }')"
PIXEL_H="$(sips -g pixelHeight "$PNG" | awk '/pixelHeight/ { print $2 }')"
DPI_W="$(sips -g dpiWidth "$PNG" | awk '/dpiWidth/ { print $2 }')"
EXPECTED_W=$((WIN_W * BACKGROUND_SCALE))
EXPECTED_H=$((WIN_H * BACKGROUND_SCALE))
if [[ "$PIXEL_W" != "$EXPECTED_W" || "$PIXEL_H" != "$EXPECTED_H" ]]; then
  echo "background is ${PIXEL_W}x${PIXEL_H}, expected ${EXPECTED_W}x${EXPECTED_H}" >&2
  exit 1
fi
DPI_INT="${DPI_W%%.*}"
if [[ ! "$DPI_INT" =~ ^[0-9]+$ || "$DPI_INT" -lt 140 ]]; then
  echo "background dpi is ${DPI_W}, expected about 144" >&2
  exit 1
fi

APP_MB="$(du -sm "$APP" | awk '{ print $1 }')"
IMAGE_MB=$((APP_MB + 32))
if [[ "$IMAGE_MB" -lt 64 ]]; then
  IMAGE_MB=64
fi

# -format UDRW is rejected unless the image is created from a folder.
# Create from the app, then grow the image so Finder can write .DS_Store.
SOURCE_DIR="$(mktemp -d /tmp/personal-tools-dmg-src.XXXXXX)"
ditto "$APP" "$SOURCE_DIR/$(basename "$APP")"
echo "Creating read-write disk image (${IMAGE_MB}m)"
for attempt in 1 2 3 4 5; do
  rm -f "$RW_DMG"
  if hdiutil create \
    -srcfolder "$SOURCE_DIR" \
    -fs HFS+ \
    -volname "个人工具" \
    -format UDRW \
    "$RW_DMG"; then
    break
  fi
  if [[ "$attempt" == "5" ]]; then
    echo "hdiutil create failed after 5 attempts" >&2
    exit 1
  fi
  echo "hdiutil create failed (attempt ${attempt}), retrying" >&2
  sleep 2
done
rm -rf "$SOURCE_DIR"
SOURCE_DIR=""
CREATED_MB="$(du -sm "$RW_DMG" | awk '{ print $1 }')"
if [[ "$IMAGE_MB" -le "$CREATED_MB" ]]; then
  IMAGE_MB=$((CREATED_MB + 32))
fi
hdiutil resize -size "${IMAGE_MB}m" "$RW_DMG"

echo "Mounting read-write disk image"
ATTACH_OUT="$(hdiutil attach -mountrandom /Volumes -readwrite -noverify -noautoopen -nobrowse "$RW_DMG")"
printf '%s\n' "$ATTACH_OUT"
MOUNT_DIR="$(printf '%s\n' "$ATTACH_OUT" | awk '/\/Volumes\// { dir = $NF } END { print dir }')"
if [[ -z "$MOUNT_DIR" || ! -d "$MOUNT_DIR" ]]; then
  echo "could not find the mount directory" >&2
  exit 1
fi
echo "Mounted at $MOUNT_DIR"

ditto "$APP" "$MOUNT_DIR/$(basename "$APP")"
ln -s /Applications "$MOUNT_DIR/应用程序"
cp "$ROOT/packaging/OPEN-ME.txt" "$MOUNT_DIR/OPEN-ME.txt"
cp "$ROOT/packaging/personal-tools-log" "$MOUNT_DIR/personal-tools-log"
chmod 755 "$MOUNT_DIR/personal-tools-log"
cp "$ROOT/LICENSE" "$MOUNT_DIR/LICENSE.txt"
cp "$ROOT/THIRD_PARTY_NOTICES.md" "$MOUNT_DIR/THIRD_PARTY_NOTICES.txt"
mkdir -p "$MOUNT_DIR/.background"
cp "$PNG" "$MOUNT_DIR/.background/background.png"

sed \
  -e "s/__WIN_X__/${WIN_X}/g" \
  -e "s/__WIN_Y__/${WIN_Y}/g" \
  -e "s/__WIN_W__/${WIN_W}/g" \
  -e "s/__WIN_H__/${WIN_H}/g" \
  -e "s/__ICON_SIZE__/${ICON_SIZE}/g" \
  -e "s/__TEXT_SIZE__/${TEXT_SIZE}/g" \
  -e "s/__APP_X__/${APP_X}/g" \
  -e "s/__APP_Y__/${APP_Y}/g" \
  -e "s/__APPS_X__/${APPS_X}/g" \
  -e "s/__APPS_Y__/${APPS_Y}/g" \
  "$ROOT/packaging/dmg-window.applescript" > "$APPLESCRIPT_TMP"

osascript -e 'tell application "Finder" to activate' >/dev/null 2>&1 || true

DISK_CANDIDATES=("$(basename "$MOUNT_DIR")" "个人工具")
LAYOUT_OK=0
for attempt in 1 2 3; do
  DISK_NAME="${DISK_CANDIDATES[$(((attempt - 1) % ${#DISK_CANDIDATES[@]}))]}"
  echo "Finder layout attempt ${attempt} using disk name ${DISK_NAME}"
  sleep $((attempt + 4))
  if osascript "$APPLESCRIPT_TMP" "$DISK_NAME" "$MOUNT_DIR"; then
    LAYOUT_OK=1
    break
  fi
  echo "Finder layout attempt ${attempt} failed" >&2
done
if [[ "$LAYOUT_OK" != "1" ]]; then
  echo "Finder did not write the disk image layout" >&2
  exit 1
fi

for _ in $(seq 1 20); do
  if [[ -s "$MOUNT_DIR/.DS_Store" ]]; then
    break
  fi
  sleep 1
done
if [[ ! -s "$MOUNT_DIR/.DS_Store" ]]; then
  echo "Finder did not write .DS_Store" >&2
  exit 1
fi
sleep 2

# Hide the docs after Finder has recorded the two icon positions.
chflags hidden "$MOUNT_DIR/OPEN-ME.txt"
chflags hidden "$MOUNT_DIR/personal-tools-log"
chflags hidden "$MOUNT_DIR/LICENSE.txt"
chflags hidden "$MOUNT_DIR/THIRD_PARTY_NOTICES.txt"
chmod -Rf go-w "$MOUNT_DIR" >/dev/null 2>&1 || true

if [[ "$(uname -m)" == "arm64" ]]; then
  bless --folder "$MOUNT_DIR" || echo "bless did not mark the volume folder"
else
  bless --folder "$MOUNT_DIR" --openfolder "$MOUNT_DIR" || echo "bless did not mark the volume folder"
fi

sleep 2
sync

DETACHED=0
for attempt in 1 2 3 4 5; do
  if hdiutil detach "$MOUNT_DIR"; then
    DETACHED=1
    MOUNT_DIR=""
    break
  fi
  echo "detach failed (attempt ${attempt}), retrying" >&2
  sleep 2
done
if [[ "$DETACHED" != "1" ]]; then
  hdiutil detach -force "$MOUNT_DIR"
  MOUNT_DIR=""
fi

echo "Compressing disk image"
rm -f "$DMG_OUT"
hdiutil convert "$RW_DMG" -format UDZO -imagekey zlib-level=9 -ov -o "$DMG_OUT"
rm -f "$RW_DMG"
RW_DMG=""
echo "Dmg: $DMG_OUT"
