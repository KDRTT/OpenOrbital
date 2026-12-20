#!/usr/bin/env python3
"""DEV ONLY: regenerate the built-in icon set (Lucide) that the block editor offers.

Writes
  Resources/lucide-icons.json   every icon as SVG path data on Lucide's 24 x 24 grid, with its search words
                                (tags and old names) and categories
  Resources/Lucide-LICENSE.txt  Lucide's LICENSE file, whole (ISC, plus MIT for the icons that come from Feather)

from two official sources of one pinned Lucide release, each checked against a pinned SHA-256:
  - the npm package lucide-static (icon-nodes.json: the drawing; tags.json; LICENSE)
  - the GitHub release tarball of lucide-icons/lucide (icons/*.json: categories and old names; categories/*.json)

Brand logos are never shipped (repo rule): an icon in a "brands" category, or named in BRAND_NAMES, is dropped and
listed. Lucide 1.x has neither (its brand icons were removed before 1.0); the check stays for a later version.

Usage: scripts/dev/make-lucide.py            (downloads into a new temporary folder; nothing is run from it)
To move to a newer Lucide: change VERSION and the two hashes (the script prints the hashes it found when they differ),
read the new LICENSE, run it, look at the icons in the block editor, and note the version in docs/history/PLAN-app-layouts.md.
"""
import hashlib
import io
import json
import os
import re
import sys
import tarfile
import tempfile
import urllib.request

VERSION = "1.50.0"
NPM_URL = f"https://registry.npmjs.org/lucide-static/-/lucide-static-{VERSION}.tgz"
NPM_SHA256 = "b23b1b4c30dbf0877eee2087275f48310b45a098e537ba83598cce1ea553dce6"
GITHUB_URL = f"https://codeload.github.com/lucide-icons/lucide/tar.gz/refs/tags/{VERSION}"
GITHUB_SHA256 = "6b0277b1ada6691746eb614e7e223467257bedad047f426814e8d0395379f64b"

# Names of brand logos Lucide shipped before 1.0, in case one comes back.
BRAND_NAMES = {
    "chrome", "codepen", "codesandbox", "dribbble", "facebook", "figma", "framer", "github", "gitlab", "instagram",
    "linkedin", "pocket", "rail-symbol", "slack", "trello", "twitch", "twitter", "youtube",
}

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
OUT_ICONS = os.path.join(ROOT, "Resources", "lucide-icons.json")
OUT_LICENSE = os.path.join(ROOT, "Resources", "Lucide-LICENSE.txt")


def fetch(url, sha256):
    with urllib.request.urlopen(url) as response:
        data = response.read()
    found = hashlib.sha256(data).hexdigest()
    if found != sha256:
        sys.exit(f"{url}: SHA-256 {found}, expected {sha256}. Check the release before changing the pin.")
    return data


def members(data, wanted):
    """The files of a tarball whose path matches `wanted`, by path (read in memory, never extracted or run)."""
    out = {}
    with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as tar:
        for member in tar.getmembers():
            if member.isfile() and re.search(wanted, member.name):
                out[member.name] = tar.extractfile(member).read()
    return out


def number(text):
    value = float(text)
    return str(int(value)) if value == int(value) else repr(value)


def path_data(tag, a):
    """One SVG element as path data. Filled elements (Lucide's dots) start with "F": they are filled and stroked."""
    if tag == "path":
        d = a["d"]
    elif tag in ("circle", "ellipse"):
        cx, cy = float(a["cx"]), float(a["cy"])
        rx = float(a.get("r", a.get("rx", 0)))
        ry = float(a.get("r", a.get("ry", 0)))
        d = (f"M{number(cx - rx)} {number(cy)}a{number(rx)} {number(ry)} 0 1 0 {number(2 * rx)} 0"
             f"a{number(rx)} {number(ry)} 0 1 0 {number(-2 * rx)} 0z")
    elif tag == "rect":
        x, y = float(a.get("x", 0)), float(a.get("y", 0))
        w, h = float(a["width"]), float(a["height"])
        rx = float(a.get("rx", a.get("ry", 0)))
        ry = float(a.get("ry", a.get("rx", 0)))
        rx, ry = min(rx, w / 2), min(ry, h / 2)
        if rx and ry:
            d = (f"M{number(x + rx)} {number(y)}H{number(x + w - rx)}a{number(rx)} {number(ry)} 0 0 1 {number(rx)} {number(ry)}"
                 f"V{number(y + h - ry)}a{number(rx)} {number(ry)} 0 0 1 {number(-rx)} {number(ry)}H{number(x + rx)}"
                 f"a{number(rx)} {number(ry)} 0 0 1 {number(-rx)} {number(-ry)}V{number(y + ry)}"
                 f"a{number(rx)} {number(ry)} 0 0 1 {number(rx)} {number(-ry)}z")
        else:
            d = f"M{number(x)} {number(y)}h{number(w)}v{number(h)}h{number(-w)}z"
    elif tag == "line":
        d = f"M{number(float(a['x1']))} {number(float(a['y1']))}L{number(float(a['x2']))} {number(float(a['y2']))}"
    elif tag in ("polyline", "polygon"):
        points = [number(float(p)) for p in re.split(r"[\s,]+", a["points"].strip())]
        pairs = [f"{points[i]} {points[i + 1]}" for i in range(0, len(points) - 1, 2)]
        d = "M" + "L".join(pairs) + ("z" if tag == "polygon" else "")
    else:
        sys.exit(f"unknown SVG element {tag}")
    filled = a.get("fill", "none") not in ("none", "")
    return ("F" if filled else "") + d


def main():
    npm = members(fetch(NPM_URL, NPM_SHA256), r"^package/(icon-nodes\.json|tags\.json|LICENSE)$")
    github = members(fetch(GITHUB_URL, GITHUB_SHA256), r"^lucide-[^/]+/(icons/[^/]+\.json|categories/[^/]+\.json|LICENSE)$")

    license_text = npm["package/LICENSE"].decode()
    for needed in ("ISC License", "Lucide Icons and Contributors", "derived from the Feather project",
                   "The MIT License (MIT)", "Cole Bemis"):
        if needed not in license_text:
            sys.exit(f"LICENSE no longer says {needed!r}: read it before shipping this version.")
    github_license = next(v for k, v in github.items() if k.endswith("/LICENSE")).decode()
    if github_license != license_text:
        sys.exit("The npm package's LICENSE differs from the release's: read both.")

    nodes = json.loads(npm["package/icon-nodes.json"])
    tags = json.loads(npm["package/tags.json"])
    meta = {os.path.basename(k)[:-5]: json.loads(v) for k, v in github.items() if "/icons/" in k}
    categories = {os.path.basename(k)[:-5]: json.loads(v)["title"] for k, v in github.items() if "/categories/" in k}

    icons, dropped = [], []
    for name in sorted(nodes):
        info = meta.get(name, {})
        cats = info.get("categories", [])
        if name in BRAND_NAMES or "brands" in cats:
            dropped.append(name)
            continue
        aliases = [alias["name"] if isinstance(alias, dict) else alias for alias in info.get("aliases", [])]
        paths = [path_data(tag, attributes) for tag, attributes in nodes[name]]
        icons.append([name, paths, tags.get(name, []), cats, aliases])

    categories.pop("brands", None)
    out = {
        "lucide": VERSION,
        "source": f"lucide-static {VERSION} (npm) and lucide-icons/lucide {VERSION} (GitHub); ISC, see Lucide-LICENSE.txt",
        "categories": dict(sorted(categories.items())),
        "icons": icons,
    }
    with open(OUT_ICONS, "w") as f:
        json.dump(out, f, separators=(",", ":"), ensure_ascii=False)
        f.write("\n")
    with open(OUT_LICENSE, "w") as f:
        f.write(license_text)
    print(f"Lucide {VERSION}: {len(icons)} icons, {len(categories)} categories, "
          f"{os.path.getsize(OUT_ICONS) // 1024} KB; dropped as brands: {dropped or 'none'}")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as scratch:
        os.chdir(scratch)
        main()
