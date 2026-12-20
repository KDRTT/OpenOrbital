#!/usr/bin/env python3
"""Open Orbital's colour picture of the SpaceMouse Wireless (Resources/device-wireless.png, 960 x 720).

Our own illustration, drawn from the line-art shapes of the SpaceMouse Wireless's recipe (same outline, cap and buttons;
Resources/Recipes/openorbital.spacemouse-wireless.openorbital-recipe) in the style of
device-enterprise.png: dark body, lighter edge, blue LED ring. No 3Dconnexion image is used.

Usage:  scripts/dev/device_wireless_art.py OUT.svg     then render it to the PNG:
        swift scripts/dev/render_svg.swift OUT.svg Resources/device-wireless.png 960 720
"""
import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lineart import load

_top = load("openorbital.spacemouse-wireless")["drawings"][0]
WIRELESS_OUTLINE = ('path', _top["outline"]["path"])
WIRELESS_LEFT, WIRELESS_RIGHT = (next(k["path"] for k in _top["keys"] if k["key"] == side) for side in ("left", "right"))
_ring = next(d["ellipse"] for d in _top["details"] if d["style"] == "accent")       # the LED ring around the cap
WIRELESS_CAP = (_ring[0] + _ring[2] // 2, _ring[1] + _ring[3] // 2)

SCALE = 1.5                      # 400-unit drawing -> 600 px
OX, OY = 480 - 200 * SCALE, 360 - 200 * SCALE
cx, cy = WIRELESS_CAP

svg = f'''<svg xmlns="http://www.w3.org/2000/svg" width="960" height="720" viewBox="0 0 960 720">
<defs>
  <linearGradient id="body" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#2A2B2F"/><stop offset="1" stop-color="#1B1C1F"/>
  </linearGradient>
  <linearGradient id="button" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#34353A"/><stop offset="1" stop-color="#26272B"/>
  </linearGradient>
  <radialGradient id="cap" cx="0.42" cy="0.36" r="0.7">
    <stop offset="0" stop-color="#3B3C41"/><stop offset="0.6" stop-color="#232428"/><stop offset="1" stop-color="#16171A"/>
  </radialGradient>
  <radialGradient id="dome" cx="0.4" cy="0.32" r="0.6">
    <stop offset="0" stop-color="#4A4B50" stop-opacity="0.9"/><stop offset="1" stop-color="#2A2B2F" stop-opacity="0"/>
  </radialGradient>
  <radialGradient id="shadow" cx="0.5" cy="0.5" r="0.5">
    <stop offset="0" stop-color="#000000" stop-opacity="0.28"/><stop offset="1" stop-color="#000000" stop-opacity="0"/>
  </radialGradient>
</defs>
<ellipse cx="480" cy="372" rx="330" ry="330" fill="url(#shadow)"/>
<g transform="translate({OX} {OY}) scale({SCALE})">
  <path d="{WIRELESS_OUTLINE[1]}" fill="url(#body)" stroke="#3C3D42" stroke-width="1.6"/>
  <path d="{WIRELESS_LEFT}" fill="url(#button)" stroke="#45464C" stroke-width="1.2" stroke-linejoin="round"/>
  <path d="{WIRELESS_RIGHT}" fill="url(#button)" stroke="#45464C" stroke-width="1.2" stroke-linejoin="round"/>
  <circle cx="{cx}" cy="{cy}" r="118" fill="none" stroke="#2E7BFF" stroke-opacity="0.12" stroke-width="16"/>
  <circle cx="{cx}" cy="{cy}" r="116" fill="none" stroke="#2E7BFF" stroke-opacity="0.3" stroke-width="9"/>
  <circle cx="{cx}" cy="{cy}" r="114" fill="none" stroke="#2E7BFF" stroke-width="4.5"/>
  <circle cx="{cx}" cy="{cy}" r="106" fill="url(#cap)" stroke="#111214" stroke-width="2"/>
  <circle cx="{cx}" cy="{cy}" r="76" fill="url(#dome)" stroke="#3E3F44" stroke-width="1"/>
</g>
</svg>
'''

if __name__ == "__main__":
    if len(sys.argv) != 2:
        print(__doc__); sys.exit(2)
    open(sys.argv[1], "w").write(svg)
