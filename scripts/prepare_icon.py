#!/usr/bin/env python3
"""Prepare the app icon from packaging/AppIcon-1024.png.

That file is the selected twelve-tile mark. The 1024 image is copied unchanged.
Smaller sizes are area averages of it, so a 16px icon still shows the 3 by 4
grid. This script does not draw an eyedropper.
"""

import os
import shutil
import struct
import sys
import tempfile
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOURCE = os.path.join(ROOT, "packaging", "AppIcon-1024.png")

# Centers of the twelve tiles in the 1024 source, row by row.
TILES = (
    (236, 328, (255, 255, 255)),
    (420, 328, (125, 211, 252)),
    (604, 328, (255, 198, 92)),
    (788, 328, (255, 143, 163)),
    (236, 512, (165, 180, 252)),
    (420, 512, (255, 178, 61)),
    (604, 512, (95, 234, 212)),
    (788, 512, (253, 230, 138)),
    (236, 696, (253, 164, 175)),
    (420, 696, (147, 197, 253)),
    (604, 696, (196, 181, 253)),
    (788, 696, (255, 255, 255)),
)
BLUE = (45, 120, 243)

ICONSET = (
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
)


def fail(message):
    print(f"ICON CHECK FAILED: {message}", file=sys.stderr)
    return 1


def read_png(path):
    data = open(path, "rb").read()
    return decode_png(data)


def decode_png(data):
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("not a PNG")
    index = 8
    width = height = None
    compressed = b""
    while index < len(data):
        length = struct.unpack(">I", data[index : index + 4])[0]
        tag = data[index + 4 : index + 8]
        payload = data[index + 8 : index + 8 + length]
        if tag == b"IHDR":
            width, height, bit, color, _comp, _filter, interlace = struct.unpack(">IIBBBBB", payload)
            if bit != 8 or color != 6 or interlace != 0:
                raise ValueError(f"PNG must be 8-bit RGBA, got bit {bit} color {color}")
        elif tag == b"IDAT":
            compressed += payload
        elif tag == b"IEND":
            break
        index += 12 + length
    if width is None:
        raise ValueError("PNG has no header")
    raw = zlib.decompress(compressed)
    stride = width * 4
    rows = []
    previous = bytearray(stride)
    position = 0

    def paeth(left, up, upper_left):
        estimate = left + up - upper_left
        left_distance = abs(estimate - left)
        up_distance = abs(estimate - up)
        upper_left_distance = abs(estimate - upper_left)
        if left_distance <= up_distance and left_distance <= upper_left_distance:
            return left
        if up_distance <= upper_left_distance:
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
            raise ValueError(f"unsupported PNG filter {filter_type}")
        rows.append(row)
        previous = row
    return width, height, rows


def write_png(path, width, height, rows):
    def chunk(tag, payload):
        return struct.pack(">I", len(payload)) + tag + payload + struct.pack(">I", zlib.crc32(tag + payload) & 0xFFFFFFFF)

    raw = bytearray()
    stride = width * 4
    for row in rows:
        raw.append(0)
        raw.extend(row[:stride])
    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(bytes(raw), 9))
    png += chunk(b"IEND", b"")
    with open(path, "wb") as handle:
        handle.write(png)


def pixel(rows, x, y):
    offset = x * 4
    row = rows[y]
    return (row[offset], row[offset + 1], row[offset + 2], row[offset + 3])


def color_distance(left, right):
    return sum((left[channel] - right[channel]) ** 2 for channel in range(3))


def assert_source(width, height, rows):
    if (width, height) != (1024, 1024):
        raise ValueError(f"icon source is {width}x{height}, expected 1024x1024")
    if pixel(rows, 0, 0)[3] != 0 or pixel(rows, width - 1, height - 1)[3] != 0:
        raise ValueError("icon source outer corners are not transparent")
    for x, y, expected in TILES:
        found = pixel(rows, x, y)
        if found[3] != 255 or found[:3] != expected:
            raise ValueError(f"tile at {x},{y} is {found}, expected {expected}")


def scale(rows, size):
    source = len(rows)
    if size == source:
        return rows
    if source % size != 0:
        raise ValueError(f"cannot scale {source} to {size}")
    block = source // size
    scaled = []
    for y in range(size):
        row = bytearray(size * 4)
        for x in range(size):
            red = green = blue = alpha = 0
            for sy in range(y * block, (y + 1) * block):
                source_row = rows[sy]
                for sx in range(x * block, (x + 1) * block):
                    offset = sx * 4
                    sample_alpha = source_row[offset + 3]
                    red += source_row[offset] * sample_alpha
                    green += source_row[offset + 1] * sample_alpha
                    blue += source_row[offset + 2] * sample_alpha
                    alpha += sample_alpha
            if alpha == 0:
                continue
            count = block * block
            row[x * 4] = red // alpha
            row[x * 4 + 1] = green // alpha
            row[x * 4 + 2] = blue // alpha
            row[x * 4 + 3] = alpha // count
        scaled.append(row)
    return scaled


def assert_grid(rows):
    size = len(rows)
    if pixel(rows, 0, 0)[3] > 8:
        raise ValueError(f"{size}px icon corner is not transparent")
    for x, y, expected in TILES:
        sx = min(size - 1, (x * size) // 1024)
        sy = min(size - 1, (y * size) // 1024)
        found = pixel(rows, sx, sy)
        if found[3] < 200:
            raise ValueError(f"{size}px tile at {sx},{sy} is transparent")
        if color_distance(found, expected) >= color_distance(found, BLUE):
            raise ValueError(f"{size}px tile at {sx},{sy} is {found[:3]}, closer to the blue field than {expected}")


def write_iconset(directory, rows):
    os.makedirs(directory, exist_ok=True)
    for name, size in ICONSET:
        path = os.path.join(directory, name)
        if size == 1024:
            shutil.copyfile(SOURCE, path)
        else:
            write_png(path, size, size, scale(rows, size))
        scaled_width, scaled_height, scaled_rows = read_png(path)
        if (scaled_width, scaled_height) != (size, size):
            raise ValueError(f"{name} is {scaled_width}x{scaled_height}")
        assert_grid(scaled_rows)


# iconutil stores 16x16 and 32x32 as PackBits ARGB, with an ARGB header.
RAW_ARGB = {b"ic04": 16, b"ic05": 32}


def unpack_packbits(data, expected):
    """Decode the PackBits variant iconutil uses for ic04 and ic05.

    A header below 128 copies the next header+1 bytes. A header of 128 or
    more repeats the next byte (header & 0x7f) + 3 times.
    """
    output = bytearray()
    index = 0
    while len(output) < expected:
        if index >= len(data):
            raise ValueError(f"packbits ended at {len(output)} of {expected} bytes")
        header = data[index]
        index += 1
        if header < 128:
            count = header + 1
            output.extend(data[index : index + count])
            index += count
        else:
            count = (header & 0x7f) + 3
            output.extend([data[index]] * count)
            index += 1
    if len(output) != expected:
        raise ValueError(f"packbits produced {len(output)} bytes, expected {expected}")
    return output, index


def decode_argb(payload, size):
    raw = payload[4:] if payload.startswith(b"ARGB") else payload
    channel_length = size * size
    channels = []
    index = 0
    for _channel in range(4):
        channel, consumed = unpack_packbits(raw[index:], channel_length)
        channels.append(channel)
        index += consumed
    alpha, red, green, blue = channels
    rows = []
    for y in range(size):
        row = bytearray(size * 4)
        for x in range(size):
            offset = y * size + x
            base = x * 4
            row[base] = red[offset]
            row[base + 1] = green[offset]
            row[base + 2] = blue[offset]
            row[base + 3] = alpha[offset]
        rows.append(row)
    return rows


def pack_literals(data):
    packed = bytearray()
    index = 0
    while index < len(data):
        count = min(128, len(data) - index)
        packed.append(count - 1)
        packed.extend(data[index : index + count])
        index += count
    return bytes(packed)


def icns_images(path):
    data = open(path, "rb").read()
    if data[:4] != b"icns":
        raise ValueError("not an icns file")
    total = struct.unpack(">I", data[4:8])[0]
    if total != len(data):
        raise ValueError(f"icns length {total} does not match file size {len(data)}")
    images = {}
    raw_elements = {}
    kinds = []
    index = 8
    while index + 8 <= len(data):
        kind = data[index : index + 4]
        length = struct.unpack(">I", data[index + 4 : index + 8])[0]
        if length < 8 or index + length > len(data):
            raise ValueError(f"bad icns element {kind!r}")
        payload = data[index + 8 : index + length]
        kinds.append(f"{kind.decode('ascii', 'replace')}:{len(payload)}")
        raw_elements[kind] = payload
        if payload.startswith(b"\x89PNG\r\n\x1a\n"):
            width, height, rows = decode_png(payload)
            if width != height:
                raise ValueError(f"icon representation is {width}x{height}")
            images[width] = rows
        index += length
    for kind, size in RAW_ARGB.items():
        if size in images or kind not in raw_elements:
            continue
        try:
            images[size] = decode_argb(raw_elements[kind], size)
        except (ValueError, IndexError) as error:
            preview = raw_elements[kind][:8].hex()
            raise ValueError(f"could not read {kind.decode('ascii', 'replace')} ({preview}): {error}") from error
    return images, kinds, raw_elements


def describe_alpha(rows):
    lines = []
    for row in rows:
        chars = []
        for x in range(len(rows)):
            alpha = row[x * 4 + 3]
            chars.append("." if alpha < 20 else "#")
        lines.append("".join(chars))
    return " / ".join(lines)


def check_icns(path):
    images, kinds, raw_elements = icns_images(path)
    required = {16, 32, 64, 128, 256, 512, 1024}
    missing = required - set(images)
    if missing:
        raise ValueError(f"icns is missing sizes {sorted(missing)}; elements {', '.join(kinds)}")
    assert_source(1024, 1024, images[1024])
    try:
        assert_grid(images[16])
        assert_grid(images[32])
    except ValueError as error:
        raise ValueError(f"{error}; 16px mask {describe_alpha(images[16])}") from error
    print("icon: 1024 source matches the twelve-tile mark")
    print("icon elements: " + ", ".join(kinds))
    print("icon 16px and 32px grids: twelve tiles remain distinct from the blue field")


def self_test():
    repeated, consumed = unpack_packbits(bytes([0x80, 0x11, 0x00, 0x22]), 4)
    if repeated != bytes([0x11, 0x11, 0x11, 0x22]) or consumed != 4:
        raise ValueError("icon packbits repeat count is wrong")
    _width, _height, rows = read_png(SOURCE)
    assert_source(1024, 1024, rows)
    with tempfile.TemporaryDirectory() as directory:
        write_iconset(directory, rows)
        source_bytes = open(SOURCE, "rb").read()
        copied = open(os.path.join(directory, "icon_512x512@2x.png"), "rb").read()
        if copied != source_bytes:
            raise ValueError("1024 icon was recompressed")
        elements = []
        for name, size in ICONSET:
            blob = open(os.path.join(directory, name), "rb").read()
            if size == 16:
                _width, _height, small_rows = decode_png(blob)
                channels = [bytearray(256) for _channel in range(4)]
                for y, row in enumerate(small_rows):
                    for x in range(16):
                        red, green, blue, alpha = row[x * 4 : x * 4 + 4]
                        offset = y * 16 + x
                        channels[0][offset] = alpha
                        channels[1][offset] = red
                        channels[2][offset] = green
                        channels[3][offset] = blue
                raw = b"ARGB" + b"".join(pack_literals(channel) for channel in channels)
                elements.append(b"ic04" + struct.pack(">I", 8 + len(raw)) + raw)
                continue
            elements.append(b"icnS" + struct.pack(">I", 8 + len(blob)) + blob)
        body = b"".join(elements)
        icns_path = os.path.join(directory, "AppIcon.icns")
        with open(icns_path, "wb") as handle:
            handle.write(b"icns" + struct.pack(">I", 8 + len(body)) + body)
        check_icns(icns_path)
    print("prepare_icon self-test passed")
    return 0


def main(argv):
    if argv == ["--self-test"]:
        try:
            return self_test()
        except (OSError, ValueError) as error:
            return fail(str(error))
    if len(argv) == 2 and argv[0] == "--write-iconset":
        try:
            width, height, rows = read_png(SOURCE)
            assert_source(width, height, rows)
            write_iconset(argv[1], rows)
        except (OSError, ValueError) as error:
            return fail(str(error))
        print(f"wrote iconset {argv[1]}")
        return 0
    if len(argv) == 2 and argv[0] == "--check-icns":
        try:
            check_icns(argv[1])
        except (OSError, ValueError) as error:
            return fail(str(error))
        return 0
    print("usage: prepare_icon.py --write-iconset DIR | --check-icns FILE | --self-test", file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
