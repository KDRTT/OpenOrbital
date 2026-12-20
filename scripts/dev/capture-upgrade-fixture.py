#!/usr/bin/env python3
"""DEV ONLY: prints the stored settings of this Mac's Open Orbital installation in the shape of an upgrade fixture
(Tests/Fixtures/upgrade/<version>/defaults.plist), with nothing personal left in it. docs/history/DESIGN-stage-B.md, section 7.

It only reads: `defaults export com.kdrtt.openorbital -` (the app's own preferences domain), or a plist file given
with --from. It writes nothing but its output, to stdout. Never commit what it prints from your own Mac without
reading it; for a release fixture, run it in a fresh macOS user account (section 7.3).

What it keeps:
  - only keys that are stored settings (the table PATTERNS below, the same as `StoredKeys.all` in
    Sources/OpenOrbitalCore/StoredKeys.swift; a test keeps the two equal). Status keys (status.*), window state (ui.*),
    setupShown, debugKeys, AppKit's NS* keys and every key it does not know are left out and only counted;
  - each key's name, except the parts that can name the user's apps: a bundle id in a key, and a layout id, are replaced
    by com.example.app1, com.example.app2, ... (the same id gets the same placeholder everywhere). The built-in apps
    and layers (BUILT_IN below) and device names are kept;
  - each value's type and shape, never its content: a bool becomes true, a whole number 0, a number 0.0, a text "text",
    a date 2001-01-01, a list keeps its length, a dictionary keeps field names that look like field names (letters and
    digits, no dots: "sha256", "name") and gets key1, key2, ... for the others (recipe ids, bundle ids), and data
    holding JSON keeps its JSON structure the same way. Data that is not JSON becomes empty data.
So no bundle id of the user's own apps, no file path, no link, no label, no layout contents.

Usage: scripts/dev/capture-upgrade-fixture.py [--from exported.plist] > defaults.plist
"""
import datetime
import json
import plistlib
import re
import subprocess
import sys

DOMAIN = "com.kdrtt.openorbital"

# Every stored settings key: (pattern, type). Same order and text as StoredKeys.all.
PATTERNS = [
    ("mode", "string"),
    ("scrollInverted", "bool"),
    ("usageWindow", "string"),
    ("ledAttention", "bool"),
    ("showSessions", "bool"),
    ("navBridge", "bool"),
    ("bridgeSpeed", "double"),
    ("general.language", "string"),
    ("recipes.off", "stringList"),
    ("recipes.removed", "dictionary"),
    ("layout.migrated", "integer"),
    ("settings.formatVersion", "integer"),
    ("backups.own", "dictionary"),
    ("assistants.enabled", "bool"),
    ("navBridgePort", "bool"),
    ("stream.approved", "dictionary"),
    ("stream.app.<bundle>.background", "bool"),
    ("recipes.approved", "dictionary"),
    ("blocks.built", "json"),
    ("device.cadMouseProWireless.smoothScrolling", "bool"),
    ("device.cadMouseProWireless.style", "string"),
    ("device.cadMouseProWireless.smoothness", "double"),
    ("device.cadMouseProWireless.speed", "double"),
    ("device.cadMouseProWireless.glide", "bool"),
    ("device.cadMouseProWireless.momentumLength", "double"),
    ("device.cadMouseProWireless.acceleration", "double"),
    ("device.cadMouseProWireless.reverse", "bool"),
    ("device.cadMouseProWireless.excludedApps", "stringList"),
    ("device.cadMouseProWireless.button.<cadButton>", "string"),
    ("device.spaceMouseEnterprise.key.<sideKey>", "string"),
    ("device.spaceMouseWireless.button.<wirelessButton>", "string"),
    ("device.spaceMouseWireless.bridgeSpeed", "double"),
    ("device.<device>.bridgeAxes", "json"),
    ("device.<device>.app.<bundle>.bridgeAxes", "json"),
    ("device.<device>.app.<bundle>.streamAxes", "json"),
    ("layout.<device>.<layout>", "json"),
    ("layout.<device>._pinned", "json"),
    ("layout.<device>._screenKeys", "json"),
    ("focus.<device>.app.<bundle>.behaviour", "string"),
    ("focus.<device>.app.<bundle>.snap", "bool"),
    ("focus.<device>.part.<part>", "string"),
    ("focus.<device>.lock", "stringList"),
    ("special.<device>.pair.<first>.<second>", "string"),
    ("layout.<device>.<layout>@<context>", "json"),
    ("device.<addedDevice>.bridgeSpeed", "double"),
    ("device.<addedDevice>.scrollInverted", "bool"),
    ("device.<addedDevice>.pair.<heldKey>.<pressedKey>", "string"),
    ("device.<device>.app.<bundle>.capSpeed", "double"),
    ("device.<device>.app.<bundle>.scrollInverted", "bool"),
    ("special.<device>.pair.<first>.<second>.app.<bundle>", "string"),
    ("device.<addedDevice>.pair.<heldKey>.<pressedKey>.app.<bundle>", "string"),
]

# The names an enum-like placeholder stands for (FocusPart, CadMouseButton, WirelessButton, EnterpriseKeyID).
PARTS = ["display", "keys", "cap", "buttons", "wheel"]
CAD_BUTTONS = ["middle", "thumbBack", "thumbForward", "radial"]
WIRELESS_BUTTONS = ["left", "right"]
SIDE_KEYS = ["esc", "enter", "tab", "shift", "ctrl", "alt", "space", "menu", "delete", "roll", "topBottom",
             "frontBack", "rightLeft", "iso", "fit"]
ALL_KEYS = ["display1", "display2", "display3", "display4", "display5", "display6", "display7", "display8", "display9",
            "display10", "display11", "display12", "esc", "enter", "tab", "shift", "ctrl", "alt", "space", "menu",
            "delete", "v1", "v2", "v3", "roll", "topBottom", "frontBack", "rightLeft", "lock", "iso", "fit"]

DOTTED = r"[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)*"
PLACEHOLDERS = {
    "device": r"(?:[a-z][A-Za-z0-9-]{0,39}|3dconnexion-[0-9a-f]{4})",
    "bundle": DOTTED,
    "layout": r"(?!_)" + DOTTED,
    "context": r"[a-z][a-z0-9.-]{0,39}",
    "part": "(?:%s)" % "|".join(PARTS),
    "cadButton": "(?:%s)" % "|".join(CAD_BUTTONS),
    "wirelessButton": "(?:%s)" % "|".join(WIRELESS_BUTTONS),
    "sideKey": "(?:%s)" % "|".join(SIDE_KEYS),
    "first": "(?:%s)" % "|".join(ALL_KEYS),
    "second": "(?:%s)" % "|".join(ALL_KEYS),
    "addedDevice": r"(?!(?:spaceMouseEnterprise|cadMouseProWireless|spaceMouseWireless|other)\.)[a-z][A-Za-z0-9-]{0,39}",
    "heldKey": r"[a-z][A-Za-z0-9]{0,31}",
    "pressedKey": r"[a-z][A-Za-z0-9]{0,31}",
}

NOT_STORED_NAMES = {"setupShown", "debugKeys"}                # never kept
NOT_STORED_PREFIXES = ["status.", "ui.", "NS"]

# Apps and layers that come with Open Orbital: their ids are not personal and stay.
BUILT_IN = {"any", "claude", "music", "solidcraft", "com.anthropic.claudefordesktop", "com.apple.Music",
            "io.tangencylabs.solidcraft"}

FIELD_NAME = re.compile(r"^[A-Za-z_][A-Za-z0-9_]{0,39}$|^[0-9]{1,3}$")


def compile_pattern(pattern):
    """The pattern as a regular expression with a named group per placeholder (`first` and `second` once each)."""
    out, rest = "", pattern
    while "<" in rest:
        before, rest = rest.split("<", 1)
        name, rest = rest.split(">", 1)
        out += re.escape(before) + "(?P<%s>%s)" % (name, PLACEHOLDERS[name])
    return re.compile("^" + out + re.escape(rest) + "$")


COMPILED = [(pattern, kind, compile_pattern(pattern)) for pattern, kind in PATTERNS]


class Placeholders:
    def __init__(self):
        self.apps = {}

    def app(self, text):
        if text in BUILT_IN:
            return text
        if text not in self.apps:
            self.apps[text] = "com.example.app%d" % (len(self.apps) + 1)
        return self.apps[text]

    def key(self, key, match):
        """The key with its bundle id or layout id replaced."""
        for name in ("bundle", "layout"):
            if name in match.groupdict():
                start, end = match.span(name)
                return key[:start] + self.app(key[start:end]) + key[end:]
        return key


def shape(value, counter):
    """A placeholder of the same type and shape."""
    if isinstance(value, bool):
        return True
    if isinstance(value, int):
        return 0
    if isinstance(value, float):
        return 0.0
    if isinstance(value, str):
        return "text"
    if isinstance(value, datetime.datetime):
        return datetime.datetime(2001, 1, 1)
    if isinstance(value, list):
        return [shape(item, counter) for item in value]
    if isinstance(value, bytes):
        return b""
    if isinstance(value, dict):
        out = {}
        for name, item in value.items():
            if not FIELD_NAME.match(name):
                counter[0] += 1
                name = "key%d" % counter[0]
            out[name] = shape(item, counter)
        return out
    return None                                                   # JSON null


def placeholder(value, kind):
    if kind == "json":
        try:
            return json.dumps(shape(json.loads(value), [0]), sort_keys=True).encode()
        except (ValueError, TypeError):
            return b""
    return shape(value, [0])


def main():
    args = sys.argv[1:]
    if args[:1] == ["--from"] and len(args) == 2:
        with open(args[1], "rb") as file:
            domain = plistlib.load(file)
    elif not args:
        domain = plistlib.loads(subprocess.run(["defaults", "export", DOMAIN, "-"], check=True,
                                               capture_output=True).stdout)
    else:
        sys.exit(__doc__)

    names = Placeholders()
    kept, left_out, unknown = {}, {}, 0
    for key in sorted(domain):
        reason = key if key in NOT_STORED_NAMES else next((p for p in NOT_STORED_PREFIXES if key.startswith(p)), None)
        if reason:
            left_out[reason] = left_out.get(reason, 0) + 1
            continue
        found = next(((kind, match) for _, kind, regex in COMPILED for match in [regex.match(key)] if match), None)
        if not found:
            unknown += 1
            continue
        kind, match = found
        kept[names.key(key, match)] = placeholder(domain[key], kind)

    sys.stdout.buffer.write(plistlib.dumps(kept, fmt=plistlib.FMT_XML, sort_keys=True))
    sys.stderr.write("kept %d stored keys; left out: %s; unknown keys left out: %d; app ids replaced: %d\n" % (
        len(kept), ", ".join("%s %d" % item for item in sorted(left_out.items())) or "none", unknown, len(names.apps)))


if __name__ == "__main__":
    main()
