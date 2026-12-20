#!/usr/bin/env python3
"""Review SVGs of Open Orbital's line-art drawings of its devices, read from the device recipes.

Since stage A2 the drawings live in the built-in device recipes (Resources/Recipes/openorbital.*.openorbital-recipe,
`drawings`): the recipe is the one source of truth, and the settings draw it. The shapes were traced by hand over
3Dconnexion's product photos (2026-12-02); no photo is shipped. Edit a drawing in its recipe; the validator and the tests
check it.

Usage:  scripts/dev/lineart.py svg DIR [square]   write a dark and a light SVG of every drawing (for OpenPencil or FigCraft)

Shapes in a recipe are {"rect": [x, y, w, h], "radius": r}, {"ellipse": [x, y, w, h]} or {"path": "M … L … C … Z"} with
whole numbers. Styles for decoration: line (full strength), fine (half strength), accent (the blue of the LED ring).
"""
import json, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
RECIPES = os.path.join(HERE, "..", "..", "Resources", "Recipes")
DEVICES = ["openorbital.spacemouse-enterprise", "openorbital.cadmouse-pro-wireless", "openorbital.spacemouse-wireless"]

def load(recipe_id):
    return json.load(open(os.path.join(RECIPES, recipe_id + ".openorbital-recipe")))

def drawings():
    """(file name, drawing) for every drawing of the built-in device recipes."""
    out = []
    for recipe_id in DEVICES:
        for drawing in load(recipe_id).get("drawings", []):
            out.append((recipe_id.split(".", 1)[1] + "-" + drawing["id"], drawing))
    return out

def n(v): return "%g" % round(v, 2)

def svg_shape(s, stroke, weight, opacity=1.0):
    common = f'fill="none" stroke="{stroke}" stroke-width="{weight}" stroke-linejoin="round" stroke-linecap="round" opacity="{opacity}"'
    if "rect" in s:
        x, y, w, h = s["rect"]
        return f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{s.get("radius", 0)}" {common}/>'
    if "ellipse" in s:
        x, y, w, h = s["ellipse"]
        return f'<ellipse cx="{n(x + w / 2)}" cy="{n(y + h / 2)}" rx="{n(w / 2)}" ry="{n(h / 2)}" {common}/>'
    return f'<path d="{s["path"]}" {common}/>'

def svg_drawing(drawing, dark=True, square=False):
    blue = "#2E7BFF"
    bg, ink = ("#262320", "#F2F0EE") if dark else ("#FFFFFF", "#141414")
    w, h = drawing["width"], drawing["height"]
    box = max(w, h) + 40 if square else None
    cw, ch = (box, box) if square else (w + 40, h + 40)
    ox, oy = ((box - w) / 2, (box - h) / 2) if square else (20, 20)
    parts = [f'<rect width="{cw}" height="{ch}" fill="{bg}"/>', f'<g transform="translate({n(ox)} {n(oy)})">',
             f'<g id="outline">{svg_shape(drawing["outline"], ink, 1.6)}</g>', '<g id="details">']
    for detail in drawing.get("details", []):
        if detail["style"] == "accent": parts.append(svg_shape(detail, blue, 4 if "ellipse" in detail else 2.5))
        else: parts.append(svg_shape(detail, ink, 1.0 if detail["style"] == "line" else 0.8, 1.0 if detail["style"] == "line" else 0.5))
    parts.append('</g><g id="keys">')
    for k in drawing.get("keys", []):
        parts.append(f'<g id="{k["key"]}">' + (svg_shape(k, ink, 1.2) if k.get("drawn", True) else ''))
        box_ = k.get("rect") or k.get("ellipse")
        if k.get("text") and box_:
            x, y, bw, bh = box_
            cx, cy = x + bw / 2, y + bh / 2
            parts.append(f'<text x="{n(cx)}" y="{n(cy)}" font-family="Helvetica Neue, Arial" font-size="{k.get("textSize", 8)}" '
                         f'font-weight="500" text-anchor="middle" dominant-baseline="central" fill="{ink}" opacity="0.8" '
                         f'transform="rotate({k.get("textRotation", 0)} {n(cx)} {n(cy)})">{k["text"]}</text>')
        parts.append('</g>')
    parts.append('</g></g>')
    size_attr = 'width="1000" height="1000"' if square else f'width="{cw}" height="{ch}"'
    return f'<svg xmlns="http://www.w3.org/2000/svg" {size_attr} viewBox="0 0 {cw} {ch}">' + "".join(parts) + '</svg>'

def write_svgs(directory, square=False):
    os.makedirs(directory, exist_ok=True)
    for name, drawing in drawings():
        for dark in (True, False):
            open(os.path.join(directory, f"{name}-{'dark' if dark else 'light'}.svg"), "w").write(svg_drawing(drawing, dark, square))

if __name__ == "__main__":
    if len(sys.argv) >= 3 and sys.argv[1] == "svg":
        write_svgs(sys.argv[2], square=len(sys.argv) > 3 and sys.argv[3] == "square")
    else:
        print(__doc__)
