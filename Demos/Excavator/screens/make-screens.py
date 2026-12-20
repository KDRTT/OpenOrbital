#!/usr/bin/env python3
"""Writes the Moon Excavator's screen file for the SpaceMouse Enterprise, beside this script.

This script is the single source of `excavator.openorbital-layout`: change a tile here, run it again, and the file is
rewritten byte for byte. Plain Python 3, no packages.

    python3 Demos/Excavator/screens/make-screens.py

The file is format version 2 (docs/recipes/screen.md): ONE file with the app's own screen (no mode: shown while the demo
is not connected, or in a mode without a screen) and one screen for each mode the demo sends (see ../SCREEN.md): empty,
inreach, pulling, carrying, overpad, stopped, finished. The library of built blocks is listed once, at the top.

Every screen has the same places:
   1  2  3     4  5  6        [1,2] target (live)   [3] cargo (live)   [4,5] reach (live)   [6] clock (live)
   7  8  9    10 11 12        [7,8] main action      [9] other jaw       [10] View  [11] Home  [12] Stop
Key 9 (the other jaw) has one look everywhere and is greyed by Open Orbital when the demo reports its command
`unavailable` (holding: Grip; jaws fully open: Release; stopped: both). The loud keys pulse (at most two a screen).
Built blocks keep their ids for ever: a user's block library stores them.
"""
import json
import os

HERE = os.path.dirname(os.path.abspath(__file__))
APP = "com.kdrtt.excavator-demo"
DEVICE = "spaceMouseEnterprise"

# Colours: solid fills only (the panel has 16-bit colour).
TILE, AMBER, WHITE = "#2B2B2B", "#FFB000", "#FFFFFF"
DIM_BG, DIM = "#161616", "#5C5C5C"
CYAN = "#5CC8FF"
RED_REST_BG, RED = "#3A1010", "#FF4D4D"
RED_FILL = "#B71C1C"
GREEN_BG, GREEN_LINE = "#136B30", "#7CF29A"
AMBER_DARK, AMBER_INK = "#3A2A00", "#1A1200"

GRIP, RELEASE, VIEW, HOME, STOP = (f"command:excavator.{c}" for c in ("grip", "release", "view", "home", "stop"))


def built(ident, name, size, icon, icon_size, icon_colour, label, text_colour, background, action,
          weight="regular", text_size="medium", place="below", outline=0, outline_colour=None, pulse=False):
    """One built block, every field written out (the file carries the look, not the app's defaults)."""
    return {
        "id": ident,
        "name": name,
        "app": APP,
        "size": size,
        "icon": {"source": icon, "weight": weight, "size": icon_size, "colour": icon_colour},
        "text": {"label": label, "size": text_size, "bold": True, "place": place, "colour": text_colour},
        "tile": dict({"background": background, "outline": outline, "outlineColour": outline_colour or icon_colour,
                      "corners": 10}, **({"pulse": True} if pulse else {})),
        "behaviour": {"action": action, "pressed": "fill", "active": "never"},
    }


# ---- the main key [7,8]: calm (amber on grey), loud (green, outlined, pulsing), alarm (solid red)
def calm_main(ident, name, icon, label, action):
    return built(ident, name, 2, icon, 32, AMBER, label, WHITE, TILE, action, text_size="large", place="beside")


def loud_main(ident, name, icon, label, action):
    return built(ident, name, 2, icon, 38, WHITE, label, WHITE, GREEN_BG, action, weight="bold", text_size="large",
                 place="beside", outline=3, outline_colour=GREEN_LINE, pulse=True)


# ---- single keys
def calm(ident, name, icon, label, action, colour=AMBER):
    return built(ident, name, 1, icon, 28, colour, label, WHITE, TILE, action)


def dim(ident, name, icon, label, action):
    return built(ident, name, 1, icon, 22, DIM, label, DIM, DIM_BG, action)


B = {
    "grip": calm_main("b-exgrip", "Excavator · Grip", "line:excavator.grip", "Grip", GRIP),
    "grip-loud": loud_main("b-exgriploud", "Excavator · Grip, pod in reach", "line:excavator.grip", "GRIP", GRIP),
    "pull": built("b-expull", "Excavator · Pull it out", 2, "line:excavator.rack", 34, AMBER, "PULL OUT", WHITE, AMBER_DARK,
                  "none", weight="bold", text_size="large", place="beside", outline=2, outline_colour=AMBER),
    "release": calm_main("b-exrelease", "Excavator · Release", "line:excavator.release", "Release", RELEASE),
    "release-loud": loud_main("b-exreleaseloud", "Excavator · Release, over the pad", "line:excavator.release",
                              "RELEASE", RELEASE),
    "stopped": built("b-exstopped", "Excavator · Stopped, press for Home", 2, "line:excavator.stop", 36, WHITE,
                     "STOPPED", WHITE, RED_FILL, HOME, weight="bold", text_size="large", place="beside", pulse=True),
    "again": loud_main("b-exagain", "Excavator · Again", "line:rotate-ccw", "AGAIN", HOME),
    "grip-key": calm("b-exgripkey", "Excavator · Grip key", "line:excavator.grip", "Grip", GRIP),
    "release-key": calm("b-exreleasekey", "Excavator · Release key", "line:excavator.release", "Release", RELEASE),
    "liftoff": built("b-exliftoff", "Excavator · Lift-off", 1, "line:excavator.liftoff", 30, AMBER, "Lift-off", WHITE,
                     AMBER_DARK, "none"),
    "view": calm("b-exview", "Excavator · View", "line:excavator.cab", "View", VIEW, colour=CYAN),
    "home": calm("b-exhome", "Excavator · Home", "line:excavator.home", "Home", HOME),
    "home-dim": dim("b-exhomedim", "Excavator · Home, dim", "line:excavator.home", "Home", HOME),
    "home-amber": built("b-exhomeamber", "Excavator · Home, to recover", 1, "line:excavator.home", 30, AMBER_INK,
                        "Home", AMBER_INK, AMBER, HOME, weight="bold", pulse=True),
    "stop": built("b-exstop", "Excavator · Stop", 1, "line:excavator.stop", 28, RED, "Stop", WHITE, RED_REST_BG, STOP),
    "stop-red": built("b-exstopred", "Excavator · Stop, stopped", 1, "line:excavator.stop", 28, WHITE, "Stop", WHITE,
                      RED_FILL, STOP),
}

# The bottom row per mode: [7,8] main, [9] other jaw, [10] View, [11] Home, [12] Stop. None: the app's own screen.
MODES = [
    (None, ["grip", "release-key", "view", "home", "stop"]),
    ("empty", ["grip", "release-key", "view", "home", "stop"]),
    ("inreach", ["grip-loud", "release-key", "view", "home", "stop"]),
    ("pulling", ["pull", "release-key", "view", "home", "stop"]),
    ("carrying", ["release", "grip-key", "view", "home", "stop"]),
    ("overpad", ["release-loud", "grip-key", "view", "home", "stop"]),
    ("stopped", ["stopped", "release-key", "view", "home-amber", "stop-red"]),
    ("finished", ["again", "liftoff", "view", "home-dim", "stop"]),
]
BOTTOM_KEYS = [[7, 8], [9], [10], [11], [12]]

LIVE = [
    {"kind": "excavator.target", "keys": [1, 2]},
    {"kind": "excavator.cargo", "keys": [3]},
    {"kind": "excavator.machine", "keys": [4, 5]},
    {"kind": "excavator.clock", "keys": [6]},
]
SIDE_KEYS = {"esc": STOP, "fit": HOME}


def screen(context, bottom):
    blocks = list(LIVE)
    for keys, part in zip(BOTTOM_KEYS, bottom):
        blocks.append({"kind": "built", "keys": keys, "built": B[part]})
    out = {}
    if context:
        out["context"] = context
    out["blocks"] = blocks
    out["keys"] = SIDE_KEYS
    return out


def layout():
    used = []
    for _, bottom in MODES:
        for part in bottom:
            if part not in used:
                used.append(part)
    return {"format": "openorbital.layout", "version": 2, "name": "Moon Excavator", "app": APP, "device": DEVICE,
            "screens": [screen(context, bottom) for context, bottom in MODES],
            "builtBlocks": [B[part] for part in used]}


if __name__ == "__main__":
    text = json.dumps(layout(), indent=2, ensure_ascii=False) + "\n"
    with open(os.path.join(HERE, "excavator.openorbital-layout"), "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    print("wrote excavator.openorbital-layout")
