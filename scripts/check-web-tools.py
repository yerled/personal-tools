#!/usr/bin/env python3
"""Check that the packaged web toolbox can be opened as local files.

Reads catalog.txt. The panel lists the nine web tools as ordinary rows.
index.html stays in the package and is not a panel row. Relative href/src/url()
references from HTML and CSS are resolved. Remote http(s) links are reported
and do not fail the check.
"""

import os
import re
import sys

PANEL = [
    ("web-json", "JSON 格式化", "tools/json-format/index.html"),
    ("web-text-diff", "文本 Diff", "tools/text-diff.html"),
    ("web-qr", "二维码", "tools/qr-code.html"),
    ("web-timestamp", "时间戳", "tools/timestamp/index.html"),
    ("web-image-compress", "图片压缩", "tools/image-compress.html"),
    ("web-image-crop", "图片裁剪", "tools/image-cropper.html"),
    ("web-image-graffiti", "图片涂鸦", "tools/image-graffiti.html"),
    ("web-map-align", "地图对齐", "tools/map-aligner.html"),
    ("web-seo", "SEO 结构", "tools/seo-inspect.html"),
]
NOTICES = (
    "tools/json-format/NOTICE.txt",
    "tools/timestamp/NOTICE.txt",
)
ATTR_RE = re.compile(r"""(?:href|src)\s*=\s*["']([^"']+)["']""", re.I)
URL_RE = re.compile(r"""url\(\s*['"]?([^'")]+)['"]?\s*\)""", re.I)


def fail(message):
    print(f"WEB CHECK FAILED: {message}")
    return 1


def parse_catalog(path):
    tools = []
    for raw in open(path, encoding="utf-8"):
        line = raw.split("#", 1)[0].strip() if raw.lstrip().startswith("#") else raw.strip()
        if not line or line.startswith("#"):
            continue
        parts = line.split("\t")
        if len(parts) != 3:
            return None
        tools.append(tuple(part.strip() for part in parts))
    return tools


def is_remote(value):
    lowered = value.lower()
    return lowered.startswith(("http://", "https://", "data:", "mailto:", "javascript:", "//"))


def local_target(value):
    value = value.strip()
    if not value or value.startswith("#") or is_remote(value):
        return None
    value = value.split("#", 1)[0].split("?", 1)[0]
    return value or None


def html_without_scripts(text):
    return re.sub(r"<script\b[^>]*>.*?</script>", "", text, flags=re.I | re.S)


def references(text):
    found = []
    for match in ATTR_RE.findall(text):
        target = local_target(match)
        if target:
            found.append(target)
        elif match.strip().lower().startswith(("http://", "https://")):
            found.append(("remote", match.strip()))
    for match in URL_RE.findall(text):
        target = local_target(match)
        if target:
            found.append(target)
        elif match.strip().lower().startswith(("http://", "https://")):
            found.append(("remote", match.strip()))
    return found


def check(root):
    status = 0
    catalog_path = os.path.join(root, "catalog.txt")
    if not os.path.isfile(catalog_path):
        return fail("missing catalog.txt")
    parsed = parse_catalog(catalog_path)
    if parsed != PANEL:
        print("catalog:")
        for row in parsed or []:
            print("  " + " | ".join(row))
        status = fail("catalog.txt should list the nine web tools and not the home page")
    else:
        print("panel rows: nine web tools, no home page")
    if any(row[2] == "index.html" for row in (parsed or [])):
        status = fail("catalog.txt includes the toolbox home page")

    home_path = os.path.join(root, "index.html")
    if not os.path.isfile(home_path):
        status = fail("missing packaged index.html")
    else:
        print("packaged index.html is not a panel row")
    for _tool_id, _title, relative in PANEL:
        path = os.path.join(root, relative)
        if not os.path.isfile(path):
            status = fail(f"missing page {relative}")
        else:
            print(f"page {relative}")

    for relative in NOTICES:
        path = os.path.join(root, relative)
        if not os.path.isfile(path):
            status = fail(f"missing {relative}")
            continue
        body = open(path, encoding="utf-8").read()
        if "FeHelper" not in body:
            status = fail(f"{relative} does not name FeHelper")
        else:
            print(f"notice {relative} names FeHelper")

    eval_core = os.path.join(root, "tools", "static", "vendor", "evalCore.min.js")
    if not os.path.isfile(eval_core) or os.path.getsize(eval_core) < 1_000_000:
        status = fail("evalCore.min.js is missing or unexpectedly small")
    else:
        print(f"evalCore.min.js bytes: {os.path.getsize(eval_core)}")

    remote = []
    missing = []
    checked = 0
    for dirpath, _dirs, files in os.walk(root):
        for name in files:
            if not name.endswith((".html", ".css")):
                continue
            path = os.path.join(dirpath, name)
            text = open(path, encoding="utf-8", errors="replace").read()
            if name.endswith(".html"):
                text = html_without_scripts(text)
            for item in references(text):
                if isinstance(item, tuple):
                    remote.append(item[1])
                    continue
                checked += 1
                target = os.path.normpath(os.path.join(dirpath, item))
                root_real = os.path.realpath(root)
                if not os.path.realpath(target).startswith(root_real + os.sep) and os.path.realpath(target) != root_real:
                    missing.append(f"{os.path.relpath(path, root)} -> {item} escapes the web root")
                elif not os.path.isfile(target):
                    missing.append(f"{os.path.relpath(path, root)} -> {item}")
    print(f"local html/css references checked: {checked}")
    if missing:
        for item in missing[:30]:
            print(f"missing {item}")
        status = fail(f"{len(missing)} local reference(s) do not exist")
    unique_remote = sorted(set(remote))
    if unique_remote:
        print("remote references (not packaged):")
        for item in unique_remote:
            print(f"  {item}")
    else:
        print("remote references: none")
    if status == 0:
        print("Web tool file check passed. The pages were not opened in a browser on a Mac desktop.")
    return status


def main(argv):
    if len(argv) != 1:
        print("usage: check-web-tools.py <WebTools-directory>")
        return 2
    return check(argv[0])


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
