#!/usr/bin/env python3
"""Draw the panel row icons and the menu-bar template marks.

Panel icons are colored and distinct. Menu-bar icons are black on transparent
so AppKit can tint them on a light or dark bar. Neither menu-bar image is an
eyedropper. Standard library only.
"""

import os
import struct
import sys
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TOOL_DIR = os.path.join(ROOT, "packaging", "tool-icons")
MENU_DIR = os.path.join(ROOT, "packaging", "menu-bar")

# Panel order. The file name is the tool id the app looks up.
TOOLS = (
    "scroll-flip",
    "eyedropper",
    "log-service",
    "web-json",
    "web-text-diff",
    "web-qr",
    "web-timestamp",
    "web-image-compress",
    "web-image-crop",
    "web-image-graffiti",
    "web-map-align",
    "web-seo",
)


def write_png(path, width, height, pixels):
    def chunk(tag, payload):
        return struct.pack(">I", len(payload)) + tag + payload + struct.pack(">I", zlib.crc32(tag + payload) & 0xFFFFFFFF)

    raw = bytearray()
    stride = width * 4
    for y in range(height):
        raw.append(0)
        raw.extend(pixels[y * stride : (y + 1) * stride])
    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(bytes(raw), 9))
    png += chunk(b"IEND", b"")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as handle:
        handle.write(png)


def read_png(path):
    data = open(path, "rb").read()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError(path)
    index = 8
    width = height = None
    compressed = b""
    while index < len(data):
        length = struct.unpack(">I", data[index : index + 4])[0]
        tag = data[index + 4 : index + 8]
        payload = data[index + 8 : index + 8 + length]
        if tag == b"IHDR":
            width, height, bit, color, _c, _f, interlace = struct.unpack(">IIBBBBB", payload)
            if bit != 8 or color != 6 or interlace != 0:
                raise ValueError(path)
        elif tag == b"IDAT":
            compressed += payload
        elif tag == b"IEND":
            break
        index += 12 + length
    raw = zlib.decompress(compressed)
    stride = width * 4
    rows = []
    previous = bytearray(stride)
    position = 0

    def paeth(left, up, upper_left):
        estimate = left + up - upper_left
        distances = (abs(estimate - left), abs(estimate - up), abs(estimate - upper_left))
        if distances[0] <= distances[1] and distances[0] <= distances[2]:
            return left
        if distances[1] <= distances[2]:
            return up
        return upper_left

    for _y in range(height):
        filter_type = raw[position]
        position += 1
        scan = raw[position : position + stride]
        position += stride
        row = bytearray(stride)
        if filter_type == 0:
            row[:] = scan
        elif filter_type == 1:
            for x in range(stride):
                left = row[x - 4] if x >= 4 else 0
                row[x] = (scan[x] + left) & 255
        elif filter_type == 2:
            for x in range(stride):
                row[x] = (scan[x] + previous[x]) & 255
        elif filter_type == 3:
            for x in range(stride):
                left = row[x - 4] if x >= 4 else 0
                row[x] = (scan[x] + ((left + previous[x]) // 2)) & 255
        elif filter_type == 4:
            for x in range(stride):
                left = row[x - 4] if x >= 4 else 0
                upper_left = previous[x - 4] if x >= 4 else 0
                row[x] = (scan[x] + paeth(left, previous[x], upper_left)) & 255
        else:
            raise ValueError(f"bad filter in {path}")
        rows.append(row)
        previous = row
    return width, height, rows


def blend(pixels, width, x, y, red, green, blue, coverage):
    if coverage <= 0 or x < 0 or y < 0:
        return
    height = len(pixels) // (width * 4)
    if x >= width or y >= height:
        return
    offset = (y * width + x) * 4
    source_alpha = max(0.0, min(1.0, coverage))
    dest_alpha = pixels[offset + 3] / 255.0
    out_alpha = source_alpha + dest_alpha * (1.0 - source_alpha)
    if out_alpha <= 0:
        return
    for channel, value in enumerate((red, green, blue)):
        dest = pixels[offset + channel] / 255.0
        out = ((value / 255.0) * source_alpha + dest * dest_alpha * (1.0 - source_alpha)) / out_alpha
        pixels[offset + channel] = int(max(0.0, min(1.0, out)) * 255)
    pixels[offset + 3] = int(out_alpha * 255)


def cover(distance):
    return max(0.0, min(1.0, 0.5 - distance))


def stamp(pixels, width, color, field):
    height = len(pixels) // (width * 4)
    for y in range(height):
        for x in range(width):
            distance = field(x + 0.5, y + 0.5)
            blend(pixels, width, x, y, *color, cover(distance))


def rounded_box(x, y, left, top, right, bottom, radius):
    cx = min(max(x, left + radius), right - radius)
    cy = min(max(y, top + radius), bottom - radius)
    return ((x - cx) ** 2 + (y - cy) ** 2) ** 0.5 - radius


def circle(x, y, cx, cy, radius):
    return ((x - cx) ** 2 + (y - cy) ** 2) ** 0.5 - radius


def capsule(x, y, x0, y0, x1, y1, radius):
    dx = x1 - x0
    dy = y1 - y0
    length = (dx * dx + dy * dy) ** 0.5 or 1.0
    t = ((x - x0) * dx + (y - y0) * dy) / (length * length)
    t = 0.0 if t < 0 else 1.0 if t > 1 else t
    return ((x - (x0 + dx * t)) ** 2 + (y - (y0 + dy * t)) ** 2) ** 0.5 - radius


def ring(distance, thickness):
    return abs(distance + thickness / 2) - thickness / 2


def paint_round(pixels, width, color, left, top, right, bottom, radius):
    stamp(pixels, width, color, lambda x, y: rounded_box(x, y, left, top, right, bottom, radius))


def paint_circle(pixels, width, color, cx, cy, radius):
    stamp(pixels, width, color, lambda x, y: circle(x, y, cx, cy, radius))


def paint_capsule(pixels, width, color, x0, y0, x1, y1, radius):
    stamp(pixels, width, color, lambda x, y: capsule(x, y, x0, y0, x1, y1, radius))


def paint_ring(pixels, width, color, cx, cy, radius, thickness):
    stamp(pixels, width, color, lambda x, y: ring(circle(x, y, cx, cy, radius), thickness))


def blank(size):
    return bytearray(size * size * 4)


def badge(pixels, width, color):
    paint_round(pixels, width, color, 2, 2, width - 2, width - 2, 14)


def arrow_head(pixels, width, color, tip_x, tip_y, direction):
    # direction: 1 up, -1 down. A small triangle sitting on the shaft.
    height = 12
    half = 8

    def field(x, y):
        along = (tip_y - y) if direction > 0 else (y - tip_y)
        span = half * (along / height)
        return max(abs(x - tip_x) - span, -along, along - height)

    stamp(pixels, width, color, field)


def draw_scroll(pixels, width):
    badge(pixels, width, (37, 99, 235))
    paint_capsule(pixels, width, (255, 255, 255), 22, 40, 22, 24, 3.2)
    paint_capsule(pixels, width, (255, 255, 255), 42, 24, 42, 40, 3.2)
    arrow_head(pixels, width, (255, 255, 255), 22, 14, 1)
    arrow_head(pixels, width, (255, 255, 255), 42, 50, -1)


def draw_eyedropper(pixels, width):
    badge(pixels, width, (217, 119, 6))
    paint_capsule(pixels, width, (255, 255, 255), 22, 44, 44, 22, 5)
    paint_capsule(pixels, width, (255, 255, 255), 44, 22, 50, 16, 2.2)
    paint_circle(pixels, width, (255, 214, 102), 20, 46, 7)
    paint_circle(pixels, width, (255, 247, 214), 18, 44, 2.4)


def draw_log(pixels, width):
    badge(pixels, width, (22, 163, 74))
    paint_round(pixels, width, (255, 255, 255), 16, 18, 48, 24, 2.5)
    paint_round(pixels, width, (255, 255, 255), 16, 29, 42, 35, 2.5)
    paint_round(pixels, width, (255, 255, 255), 16, 40, 46, 46, 2.5)


def draw_json(pixels, width):
    badge(pixels, width, (234, 88, 12))
    paint_capsule(pixels, width, (255, 255, 255), 18, 16, 18, 48, 2.4)
    paint_capsule(pixels, width, (255, 255, 255), 18, 16, 28, 16, 2.4)
    paint_capsule(pixels, width, (255, 255, 255), 18, 48, 28, 48, 2.4)
    paint_capsule(pixels, width, (255, 255, 255), 18, 32, 26, 32, 2.4)
    paint_capsule(pixels, width, (255, 255, 255), 46, 16, 46, 48, 2.4)
    paint_capsule(pixels, width, (255, 255, 255), 36, 16, 46, 16, 2.4)
    paint_capsule(pixels, width, (255, 255, 255), 36, 48, 46, 48, 2.4)
    paint_capsule(pixels, width, (255, 255, 255), 38, 32, 46, 32, 2.4)


def draw_diff(pixels, width):
    badge(pixels, width, (124, 58, 237))
    paint_round(pixels, width, (255, 255, 255), 14, 16, 28, 48, 3)
    paint_round(pixels, width, (237, 233, 254), 36, 16, 50, 48, 3)
    paint_capsule(pixels, width, (255, 255, 255), 30, 26, 34, 38, 1.6)


def draw_qr(pixels, width):
    badge(pixels, width, (15, 23, 42))

    def finder(left, top):
        paint_round(pixels, width, (255, 255, 255), left, top, left + 16, top + 16, 2)
        paint_round(pixels, width, (15, 23, 42), left + 4, top + 4, left + 12, top + 12, 1)
        paint_round(pixels, width, (255, 255, 255), left + 6, top + 6, left + 10, top + 10, 1)

    finder(14, 14)
    finder(34, 14)
    finder(14, 34)
    paint_round(pixels, width, (255, 255, 255), 36, 36, 42, 42, 1)
    paint_round(pixels, width, (255, 255, 255), 44, 36, 50, 42, 1)
    paint_round(pixels, width, (255, 255, 255), 36, 44, 42, 50, 1)


def draw_clock(pixels, width):
    badge(pixels, width, (2, 132, 199))
    paint_ring(pixels, width, (255, 255, 255), 32, 32, 14, 3.2)
    paint_capsule(pixels, width, (255, 255, 255), 32, 32, 32, 20, 1.8)
    paint_capsule(pixels, width, (255, 255, 255), 32, 32, 42, 36, 1.8)


def draw_compress(pixels, width):
    badge(pixels, width, (219, 39, 119))
    paint_capsule(pixels, width, (255, 255, 255), 18, 18, 28, 28, 2.2)
    paint_capsule(pixels, width, (255, 255, 255), 46, 18, 36, 28, 2.2)
    paint_capsule(pixels, width, (255, 255, 255), 18, 46, 28, 36, 2.2)
    paint_capsule(pixels, width, (255, 255, 255), 46, 46, 36, 36, 2.2)
    arrow_head(pixels, width, (255, 255, 255), 30, 30, -1)


def draw_crop(pixels, width):
    badge(pixels, width, (13, 148, 136))
    paint_capsule(pixels, width, (255, 255, 255), 16, 16, 28, 16, 2.3)
    paint_capsule(pixels, width, (255, 255, 255), 16, 16, 16, 28, 2.3)
    paint_capsule(pixels, width, (255, 255, 255), 48, 16, 36, 16, 2.3)
    paint_capsule(pixels, width, (255, 255, 255), 48, 16, 48, 28, 2.3)
    paint_capsule(pixels, width, (255, 255, 255), 16, 48, 28, 48, 2.3)
    paint_capsule(pixels, width, (255, 255, 255), 16, 48, 16, 36, 2.3)
    paint_capsule(pixels, width, (255, 255, 255), 48, 48, 36, 48, 2.3)
    paint_capsule(pixels, width, (255, 255, 255), 48, 48, 48, 36, 2.3)


def draw_graffiti(pixels, width):
    badge(pixels, width, (220, 38, 38))
    points = [(16, 40), (24, 28), (32, 38), (40, 24), (50, 34)]
    for start, end in zip(points, points[1:]):
        paint_capsule(pixels, width, (255, 255, 255), *start, *end, 2.6)
    paint_circle(pixels, width, (254, 226, 226), 50, 34, 3.2)


def draw_map(pixels, width):
    badge(pixels, width, (5, 150, 105))
    paint_circle(pixels, width, (255, 255, 255), 32, 26, 10)
    stamp(pixels, width, (255, 255, 255), lambda x, y: max(abs(x - 32) - (50 - y) * 0.55, y - 50, 34 - y))
    paint_circle(pixels, width, (5, 150, 105), 32, 26, 4)


def draw_seo(pixels, width):
    badge(pixels, width, (79, 70, 229))
    paint_ring(pixels, width, (255, 255, 255), 28, 28, 10, 3.2)
    paint_capsule(pixels, width, (255, 255, 255), 35, 35, 48, 48, 2.6)
    paint_round(pixels, width, (255, 255, 255), 22, 24, 32, 27, 1)
    paint_round(pixels, width, (255, 255, 255), 22, 30, 30, 33, 1)


DRAW = {
    "scroll-flip": draw_scroll,
    "eyedropper": draw_eyedropper,
    "log-service": draw_log,
    "web-json": draw_json,
    "web-text-diff": draw_diff,
    "web-qr": draw_qr,
    "web-timestamp": draw_clock,
    "web-image-compress": draw_compress,
    "web-image-crop": draw_crop,
    "web-image-graffiti": draw_graffiti,
    "web-map-align": draw_map,
    "web-seo": draw_seo,
}


def menu_grid(filled):
    size = 36
    pixels = blank(size)
    cell = 6
    gap = 2
    origin_x = 3
    origin_y = 7
    color = (0, 0, 0)
    for row in range(3):
        for column in range(4):
            left = origin_x + column * (cell + gap)
            top = origin_y + row * (cell + gap)
            if filled:
                paint_round(pixels, size, color, left, top, left + cell, top + cell, 1.6)
            else:
                inset = 1.4
                stamp(
                    pixels,
                    size,
                    color,
                    lambda x, y, left=left, top=top: ring(
                        rounded_box(x, y, left + inset, top + inset, left + cell - inset, top + cell - inset, 1.2),
                        1.5,
                    ),
                )
    return pixels


def render_all():
    for tool_id in TOOLS:
        pixels = blank(64)
        DRAW[tool_id](pixels, 64)
        write_png(os.path.join(TOOL_DIR, tool_id + ".png"), 64, 64, pixels)
    write_png(os.path.join(MENU_DIR, "active.png"), 36, 36, menu_grid(True))
    write_png(os.path.join(MENU_DIR, "idle.png"), 36, 36, menu_grid(False))


def pixel(rows, x, y):
    offset = x * 4
    row = rows[y]
    return tuple(row[offset : offset + 4])


def check(tool_dir, menu_dir):
    hashes = []
    for tool_id in TOOLS:
        path = os.path.join(tool_dir, tool_id + ".png")
        width, height, rows = read_png(path)
        if (width, height) != (64, 64):
            raise ValueError(f"{tool_id} is {width}x{height}")
        if pixel(rows, 32, 32)[3] < 200:
            raise ValueError(f"{tool_id} center is empty")
        hashes.append(open(path, "rb").read())
    if len(set(hashes)) != len(TOOLS):
        raise ValueError("tool icons are not all different")
    active = open(os.path.join(menu_dir, "active.png"), "rb").read()
    idle = open(os.path.join(menu_dir, "idle.png"), "rb").read()
    if active == idle:
        raise ValueError("menu-bar states are identical")
    for name, blob in (("active", active), ("idle", idle)):
        _width, _height, rows = read_png(os.path.join(menu_dir, name + ".png"))
        colored = 0
        ink = 0
        for row in rows:
            for x in range(0, len(row), 4):
                red, green, blue, alpha = row[x : x + 4]
                if alpha == 0:
                    continue
                ink += 1
                if red > 8 or green > 8 or blue > 8:
                    colored += 1
        if ink < 20:
            raise ValueError(f"menu-bar {name} has no mark")
        if colored:
            raise ValueError(f"menu-bar {name} is not a black template")
    print(f"tool icons: {len(TOOLS)} distinct")
    print("menu-bar icons: filled grid and outline grid, template black")


def main(argv):
    if argv == ["--write"]:
        render_all()
        check(TOOL_DIR, MENU_DIR)
        print(f"wrote {TOOL_DIR} and {MENU_DIR}")
        return 0
    if len(argv) == 3 and argv[0] == "--check":
        try:
            check(argv[1], argv[2])
        except (OSError, ValueError) as error:
            print(f"ICON CHECK FAILED: {error}", file=sys.stderr)
            return 1
        return 0
    print("usage: render_tool_icons.py --write | --check TOOL_DIR MENU_DIR", file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
