#!/usr/bin/env python3
"""Check a mounted drag-install disk image without opening a Finder window.

The layout numbers come from packaging/dmg-layout.env. Icon positions are read
from .DS_Store records. Pixel samples confirm the arrow and the caption were
rasterized. This does not capture the window a person sees after double-click.
"""

import os
import plistlib
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib

UF_HIDDEN = 0x8000
HIDDEN_DOCS = (
    "OPEN-ME.txt",
    "personal-tools-log",
    "LICENSE.txt",
    "THIRD_PARTY_NOTICES.txt",
)
RECORD_TYPES = {b"blob", b"bool", b"long", b"shor", b"ustr", b"type", b"comp", b"dutc"}


def png_chunk(tag, payload):
    crc = zlib.crc32(tag + payload) & 0xFFFFFFFF
    return struct.pack(">I", len(payload)) + tag + payload + struct.pack(">I", crc)


def set_png_dpi(path, dpi):
    """Write a pHYs chunk so Finder treats the pixel buffer as a Retina image."""
    data = open(path, "rb").read()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError(f"{path} is not a PNG")
    pixels_per_meter = int(round(dpi / 0.0254))
    phys = png_chunk(b"pHYs", struct.pack(">IIB", pixels_per_meter, pixels_per_meter, 1))
    output = bytearray(data[:8])
    index = 8
    inserted = False
    while index + 12 <= len(data):
        length = struct.unpack(">I", data[index : index + 4])[0]
        end = index + 12 + length
        if end > len(data):
            raise ValueError("truncated PNG")
        tag = data[index + 4 : index + 8]
        if tag == b"pHYs":
            index = end
            continue
        if tag == b"IDAT" and not inserted:
            output.extend(phys)
            inserted = True
        output.extend(data[index:end])
        if tag == b"IEND":
            break
        index = end
    if not inserted:
        raise ValueError("PNG has no IDAT chunk")
    with open(path, "wb") as handle:
        handle.write(output)


def fail(message):
    print(f"LAYOUT CHECK FAILED: {message}")
    return 1


def load_layout(path):
    values = {}
    with open(path, encoding="utf-8") as handle:
        for raw in handle:
            line = raw.split("#", 1)[0].strip()
            if not line:
                continue
            key, value = line.split("=", 1)
            values[key] = int(value)
    required = (
        "WIN_W",
        "WIN_H",
        "ICON_SIZE",
        "APP_X",
        "APP_Y",
        "APPS_X",
        "APPS_Y",
        "BACKGROUND_SCALE",
    )
    missing = [key for key in required if key not in values]
    if missing:
        raise ValueError("layout is missing " + ", ".join(missing))
    return values


def scan_records(data):
    """Walk a .DS_Store blob for filename/code records.

    Records are stored inside a buddy allocator. A short name is not split, so
    scanning for the on-disk header finds the icon positions Finder wrote.
    """
    found = []
    limit = len(data) - 12
    index = 0
    while index < limit:
        count = int.from_bytes(data[index : index + 4], "big")
        if 1 <= count <= 64:
            name_end = index + 4 + 2 * count
            if name_end + 8 <= len(data):
                code = data[name_end : name_end + 4]
                kind = data[name_end + 4 : name_end + 8]
                if code.isalnum() and kind in RECORD_TYPES:
                    try:
                        name = data[index + 4 : name_end].decode("utf-16-be")
                    except UnicodeDecodeError:
                        name = ""
                    if name and all(character.isprintable() for character in name):
                        found.append((name, code.decode("ascii"), kind, name_end + 8))
        index += 1
    return found


def payload(data, kind, offset):
    if kind == b"blob":
        if offset + 4 > len(data):
            return None
        size = int.from_bytes(data[offset : offset + 4], "big")
        end = offset + 4 + size
        if size < 0 or end > len(data):
            return None
        return data[offset + 4 : end]
    if kind == b"bool" and offset < len(data):
        return data[offset : offset + 1]
    if kind in (b"long", b"shor") and offset + 4 <= len(data):
        return data[offset : offset + 4]
    return None


def iloc_positions(data):
    positions = []
    for name, code, kind, offset in scan_records(data):
        if code != "Iloc" or kind != b"blob":
            continue
        blob = payload(data, kind, offset)
        if not blob or len(blob) < 8:
            continue
        x, y = struct.unpack(">II", blob[:8])
        positions.append((name, x, y))
    return positions


def plist_entries(data, code_name):
    entries = []
    for name, code, kind, offset in scan_records(data):
        if code != code_name or kind != b"blob":
            continue
        blob = payload(data, kind, offset)
        if not blob:
            continue
        try:
            entries.append((name, plistlib.loads(blob)))
        except Exception:
            continue
    return entries


def read_bmp(path):
    with open(path, "rb") as handle:
        blob = handle.read()
    if blob[:2] != b"BM":
        raise ValueError("sips did not write a BMP")
    pixel_offset = struct.unpack_from("<I", blob, 10)[0]
    header_size = struct.unpack_from("<I", blob, 14)[0]
    width, height = struct.unpack_from("<ii", blob, 18)
    planes, bits = struct.unpack_from("<HH", blob, 26)
    compression = struct.unpack_from("<I", blob, 30)[0]
    if planes != 1 or bits not in (24, 32) or header_size < 40:
        raise ValueError(f"unsupported BMP header bits={bits} size={header_size}")
    top_down = height < 0
    height = abs(height)
    masks = (0x00FF0000, 0x0000FF00, 0x000000FF)
    if compression == 3 and header_size >= 56:
        masks = struct.unpack_from("<III", blob, 54)
    elif compression not in (0, 3):
        raise ValueError(f"unsupported BMP compression {compression}")

    def channel(pixel, mask):
        if mask == 0:
            return 0
        shift = (mask & -mask).bit_length() - 1
        return (pixel & mask) >> shift

    row_stride = ((bits * width + 31) // 32) * 4
    pixels = []
    for y in range(height):
        source_y = y if top_down else height - 1 - y
        row = []
        start = pixel_offset + source_y * row_stride
        for x in range(width):
            if bits == 24:
                blue, green, red = blob[start + x * 3 : start + x * 3 + 3]
            else:
                pixel = struct.unpack_from("<I", blob, start + x * 4)[0]
                red = channel(pixel, masks[0])
                green = channel(pixel, masks[1])
                blue = channel(pixel, masks[2])
            row.append((red, green, blue))
        pixels.append(row)
    return pixels


def sample(pixels, x, y):
    if y < 0 or x < 0 or y >= len(pixels) or x >= len(pixels[0]):
        return None
    return pixels[y][x]


def is_arrow_blue(pixel):
    red, green, blue = pixel
    return blue > 140 and blue > red + 30 and blue > green + 20


def is_caption_ink(pixel):
    red, green, blue = pixel
    return red < 90 and green < 90 and blue < 100


def check_pixels(background, layout):
    print("background caption drawn by the packager: 拖到这里安装")
    print("background arrow: horizontal, in the gap between the two icon centers")
    scale = layout["BACKGROUND_SCALE"]
    width = layout["WIN_W"] * scale
    height = layout["WIN_H"] * scale
    # The disk image is mounted read-only, so the BMP probe has to live elsewhere.
    probe_dir = tempfile.mkdtemp(prefix="dmg-pixel-")
    source = os.path.join(probe_dir, "background.png")
    converted = os.path.join(probe_dir, "background.bmp")
    try:
        shutil.copyfile(background, source)
        subprocess.run(
            ["sips", "-s", "format", "bmp", source, "--out", converted],
            check=True,
            stdout=subprocess.DEVNULL,
        )
        pixels = read_bmp(converted)
    finally:
        shutil.rmtree(probe_dir, ignore_errors=True)
    if len(pixels) != height or len(pixels[0]) != width:
        return fail(f"BMP probe is {len(pixels[0])}x{len(pixels)}, expected {width}x{height}")

    center_x = int(round((layout["APP_X"] + layout["APPS_X"]) / 2 * scale))
    center_y = int(round(layout["APP_Y"] * scale))
    center_pixel = sample(pixels, center_x, center_y)
    print(f"background pixel at the arrow center: {center_pixel}")
    blue = 0
    for y in range(center_y - 4, center_y + 5):
        for x in range(center_x - 8, center_x + 9):
            pixel = sample(pixels, x, y)
            if pixel and is_arrow_blue(pixel):
                blue += 1
    print(f"background arrow-colored pixels around the icon gap: {blue}")
    if blue < 8:
        return fail("the background arrow is missing between the two icon positions")

    text_top = layout["APP_Y"] + layout["ICON_SIZE"] / 2 + 48
    ink = 0
    x0 = int((layout["WIN_W"] / 2 - 130) * scale)
    x1 = int((layout["WIN_W"] / 2 + 130) * scale)
    y0 = int(text_top * scale)
    y1 = int((text_top + 40) * scale)
    for y in range(y0, y1):
        for x in range(x0, x1):
            pixel = sample(pixels, x, y)
            if pixel and is_caption_ink(pixel):
                ink += 1
    print(f"background caption-ink pixels under the icons: {ink}")
    if ink < 40:
        return fail("the Chinese caption was not drawn under the icons")
    return 0


def describe_plist(value, depth=0):
    if depth > 3:
        return "..."
    if isinstance(value, dict):
        parts = []
        for key in sorted(value, key=str):
            parts.append(f"{key}={describe_plist(value[key], depth + 1)}")
        return "{" + ", ".join(parts) + "}"
    if isinstance(value, (list, tuple)):
        return "[" + ", ".join(describe_plist(item, depth + 1) for item in value) + "]"
    if isinstance(value, bytes):
        return f"<{len(value)} bytes>"
    return repr(value)


def check_mount(mount, layout):
    app_name = "个人工具.app"
    apps_name = "应用程序"
    background = os.path.join(mount, ".background", "background.png")
    ds_store = os.path.join(mount, ".DS_Store")
    status = 0

    if not os.path.isdir(os.path.join(mount, app_name)):
        status = fail(f"missing {app_name}")
    link = os.path.join(mount, apps_name)
    if not os.path.islink(link):
        status = fail(f"{apps_name} is not a symlink")
    elif os.readlink(link) != "/Applications":
        status = fail(f"{apps_name} points at {os.readlink(link)}")
    else:
        print(f"{apps_name} -> /Applications")

    if not os.path.isfile(background):
        return fail("missing .background/background.png")
    probe = subprocess.run(
        ["sips", "-g", "pixelWidth", "-g", "pixelHeight", "-g", "dpiWidth", "-g", "dpiHeight", background],
        check=True,
        capture_output=True,
        text=True,
    )
    print(probe.stdout.strip())
    fields = {}
    for line in probe.stdout.splitlines():
        if ":" in line:
            key, value = line.split(":", 1)
            fields[key.strip()] = value.strip()
    expected_w = str(layout["WIN_W"] * layout["BACKGROUND_SCALE"])
    expected_h = str(layout["WIN_H"] * layout["BACKGROUND_SCALE"])
    if fields.get("pixelWidth") != expected_w or fields.get("pixelHeight") != expected_h:
        status = fail(f"background pixels are {fields.get('pixelWidth')}x{fields.get('pixelHeight')}")
    try:
        dpi_width = float(fields.get("dpiWidth", "0"))
    except ValueError:
        dpi_width = 0
    if dpi_width < 140:
        status = fail(f"background dpiWidth is {fields.get('dpiWidth')}")

    if not os.path.isfile(ds_store):
        return fail("missing .DS_Store")
    ds_size = os.path.getsize(ds_store)
    print(f".DS_Store bytes: {ds_size}")
    if ds_size < 500:
        status = fail(".DS_Store is too small to hold a window layout")
    data = open(ds_store, "rb").read()
    positions = iloc_positions(data)
    if not positions:
        return fail("no Iloc icon positions in .DS_Store")
    for name, x, y in positions:
        print(f"Iloc {name}: {x}, {y}")

    def matching(name):
        return [(x, y) for item, x, y in positions if item == name]

    app_pos = matching(app_name)
    apps_pos = matching(apps_name)
    if not app_pos:
        status = fail(f".DS_Store has no position for {app_name}")
    if not apps_pos:
        status = fail(f".DS_Store has no position for {apps_name}")
    if app_pos and apps_pos:
        app_x, app_y = app_pos[0]
        apps_x, apps_y = apps_pos[0]
        print(
            "expected icon centers: "
            f"{app_name} {layout['APP_X']},{layout['APP_Y']}; "
            f"{apps_name} {layout['APPS_X']},{layout['APPS_Y']}"
        )
        if abs(app_x - layout["APP_X"]) > 8 or abs(app_y - layout["APP_Y"]) > 8:
            status = fail(f"{app_name} position {app_x},{app_y} is not the left icon")
        if abs(apps_x - layout["APPS_X"]) > 8 or abs(apps_y - layout["APPS_Y"]) > 8:
            status = fail(f"{apps_name} position {apps_x},{apps_y} is not the right icon")
        if not app_x < apps_x:
            status = fail("the app icon is not to the left of 应用程序")

    if "background.png".encode("utf-16-be") not in data and b"background.png" not in data:
        status = fail(".DS_Store does not reference background.png")
    else:
        print(".DS_Store references background.png")

    for code in ("bwsp", "icvp"):
        parsed = plist_entries(data, code)
        if not parsed:
            print(f"{code}: no readable plist")
            continue
        for name, plist in parsed:
            print(f"{code} {name}: {describe_plist(plist)}")
            if code == "bwsp" and isinstance(plist, dict):
                toolbar = plist.get("ShowToolbar")
                sidebar = plist.get("ContainerShowSidebar", plist.get("ShowSidebar"))
                if toolbar is True:
                    status = fail("Finder stored ShowToolbar=true")
                if sidebar is True:
                    status = fail("Finder stored the sidebar as visible")

    visible = []
    for name in sorted(os.listdir(mount)):
        if name.startswith("."):
            continue
        path = os.path.join(mount, name)
        flags = os.lstat(path).st_flags
        hidden = bool(flags & UF_HIDDEN)
        print(f"root {name}: hidden={hidden} flags={flags:#x}")
        if not hidden:
            visible.append(name)
    if sorted(visible) != sorted((app_name, apps_name)):
        status = fail("visible root items are " + ", ".join(visible))
    for name in HIDDEN_DOCS:
        path = os.path.join(mount, name)
        if not os.path.exists(path):
            status = fail(f"missing {name}")
            continue
        flags = os.lstat(path).st_flags
        if not flags & UF_HIDDEN:
            status = fail(f"{name} is not hidden")

    if status == 0:
        status = check_pixels(background, layout)
    if status == 0:
        print(
            "DMG file check passed. The opened Finder window was not screenshotted; "
            "toolbar and sidebar visibility are reported only from .DS_Store keys."
        )
    return status


def self_test():
    app = "个人工具.app".encode("utf-16-be")
    count = struct.pack(">I", len("个人工具.app"))
    blob = struct.pack(">IIII", 180, 176, 0xFFFFFFFF, 0xFFFF0000)
    record = count + app + b"Iloc" + b"blob" + struct.pack(">I", len(blob)) + blob
    padding = b"\x00" * 16 + record + b"\x00" * 8
    positions = iloc_positions(padding)
    if positions != [("个人工具.app", 180, 176)]:
        fail(f"self-test positions {positions}")
        return 1

    width, height = 2, 2

    def bgr_row(rgb_pixels):
        raw = bytearray()
        for red, green, blue in rgb_pixels:
            raw.extend((blue, green, red))
        while len(raw) % 4:
            raw.append(0)
        return bytes(raw)

    # Stored bottom-up: the first row in the file is the bottom of the image.
    pixels_blob = bgr_row(((255, 255, 255), (255, 255, 255))) + bgr_row(((255, 0, 0), (0, 0, 255)))
    header = struct.pack(
        "<2sIHHIIiiHHIIiiII",
        b"BM",
        54 + len(pixels_blob),
        0,
        0,
        54,
        40,
        width,
        height,
        1,
        24,
        0,
        len(pixels_blob),
        0,
        0,
        0,
        0,
    )
    path = os.path.join("/tmp", "dmg-layout-self-test.bmp")
    with open(path, "wb") as handle:
        handle.write(header + pixels_blob)
    try:
        pixels = read_bmp(path)
    finally:
        os.remove(path)
    if pixels[0][0] != (255, 0, 0) or pixels[0][1] != (0, 0, 255):
        fail(f"self-test BMP top row {pixels[0]}")
        return 1
    if not is_arrow_blue((40, 90, 240)) or is_arrow_blue((255, 255, 255)):
        fail("self-test arrow color")
        return 1
    if not is_caption_ink((20, 20, 30)) or is_caption_ink((250, 250, 250)):
        fail("self-test caption ink")
        return 1
    tiny = os.path.join("/tmp", "dmg-layout-self-test.png")
    ihdr = struct.pack(">IIBBBBB", 1, 1, 8, 2, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + png_chunk(b"IHDR", ihdr) + png_chunk(b"IDAT", zlib.compress(b"\x00\xff\x00\x00")) + png_chunk(b"IEND", b"")
    with open(tiny, "wb") as handle:
        handle.write(png)
    try:
        set_png_dpi(tiny, 144)
        rewritten = open(tiny, "rb").read()
    finally:
        os.remove(tiny)
    if b"pHYs" not in rewritten:
        fail("self-test did not write pHYs")
        return 1
    print("check-dmg-layout self-test passed")
    return 0


def main(argv):
    if argv == ["--self-test"]:
        return self_test()
    if argv[:1] == ["--set-png-dpi"]:
        if len(argv) != 3:
            print("usage: check-dmg-layout.py --set-png-dpi <file.png> <dpi>")
            return 2
        try:
            set_png_dpi(argv[1], int(argv[2]))
        except (OSError, ValueError) as error:
            return fail(str(error))
        return 0
    if len(argv) != 2:
        print("usage: check-dmg-layout.py <mount> <layout.env> | --self-test")
        return 2
    try:
        layout = load_layout(argv[1])
    except (OSError, ValueError) as error:
        return fail(str(error))
    return check_mount(argv[0], layout)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
