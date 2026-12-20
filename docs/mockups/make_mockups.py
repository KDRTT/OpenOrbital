#!/usr/bin/env python3
"""Generates the screen mockups (640x150, the SpaceMouse Enterprise display) as SVG files.
Run:  python3 docs/mockups/make_mockups.py   -> writes 01-*.svg ... next to this script. Sketch opens SVG as editable vector layers."""
import os, math
OUT = os.path.dirname(os.path.abspath(__file__))
W, H = 640, 150
BG, TILE, TILE_DIM, ORANGE, RED, GREEN = "#0d0d0d", "#333333", "#1c1c1c", "#d97857", "#e64038", "#4dd966"
WHITE, GREY, GREY2 = "#ffffff", "#b3b3b3", "#808080"
FONT = "-apple-system, 'SF Pro Display', 'Helvetica Neue', Arial, sans-serif"

# keys under the screen: left block 1 2 3 / 7 8 9, right block 4 5 6 / 10 11 12
def cell(key):
    top = key in (1, 2, 3, 4, 5, 6)
    col = {1: 0, 2: 1, 3: 2, 7: 0, 8: 1, 9: 2, 4: 0, 5: 1, 6: 2, 10: 0, 11: 1, 12: 2}[key]
    left = key in (1, 2, 3, 7, 8, 9)
    x0 = 6 if left else W - 6 - 308
    return (x0 + col * 104, 4 if top else 78, 100, 68)

def span(*keys):
    cs = [cell(k) for k in keys]
    x = min(c[0] for c in cs); y = min(c[1] for c in cs)
    return (x, y, max(c[0] + c[2] for c in cs) - x, max(c[1] + c[3] for c in cs) - y)

def esc(t): return t.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")

def rect(x, y, w, h, fill, r=8, extra=""): return f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}" fill="{fill}" {extra}/>'
def text(x, y, s, size=15, fill=WHITE, weight=400, anchor="start", extra=""):
    return f'<text x="{x}" y="{y}" font-family="{FONT}" font-size="{size}" font-weight="{weight}" fill="{fill}" text-anchor="{anchor}" {extra}>{esc(s)}</text>'

def tile(key, glyph, label, state="normal", glyph_size=30):
    x, y, w, h = cell(key)
    fill = {"normal": TILE, "dim": TILE_DIM, "pressed": ORANGE, "alert": RED}[state]
    gcol = {"normal": ORANGE, "dim": "#666666", "pressed": WHITE, "alert": WHITE}[state]
    lcol = {"normal": "#d9d9d9", "dim": "#666666", "pressed": WHITE, "alert": WHITE}[state]
    return (f'<g id="key-{key}-{esc(label)}">' + rect(x, y, w, h, fill) + text(x + w / 2, y + 40, glyph, glyph_size, gcol, 700, "middle") +
            text(x + w / 2, y + h - 10, label, 14, lcol, 600, "middle") + "</g>")

def panel(box, fill=TILE_DIM): x, y, w, h = box; return rect(x, y, w, h, fill)

def svg(name, body, note):
    s = (f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}">\n<title>{esc(name)}</title>\n'
         f'<desc>{esc(note)}</desc>\n<rect width="{W}" height="{H}" fill="{BG}"/>\n{body}\n</svg>\n')
    open(os.path.join(OUT, name + ".svg"), "w").write(s)

def bar(x, y, w, h, pct, color=ORANGE, track="#4d4d4d"):
    return rect(x, y, w, h, track, h / 2) + rect(x, y, max(h, w * pct / 100), h, color, h / 2)

def donut(cx, cy, r, pct, color=ORANGE, sw=11):
    c = 2 * math.pi * r
    return (f'<circle cx="{cx}" cy="{cy}" r="{r}" fill="none" stroke="#4d4d4d" stroke-width="{sw}"/>'
            f'<circle cx="{cx}" cy="{cy}" r="{r}" fill="none" stroke="{color}" stroke-width="{sw}" stroke-linecap="round" '
            f'stroke-dasharray="{c * pct / 100:.1f} {c:.1f}" transform="rotate(-90 {cx} {cy})"/>')

# ---- 01 Claude, idle (the screen built today) --------------------------------------------------------------------------------------
body = "".join([tile(1, "+", "New chat"), tile(2, "☰", "Sidebar"), tile(3, "?", "Search"),
                tile(4, "↑", "Send"), tile(5, "⧉", "Copy reply"), tile(6, "■", "Stop")])
ux, uy, uw, uh = span(7, 8, 9)
body += panel((ux, uy, uw, uh)) + text(ux + 14, uy + 46, "63%", 36, WHITE, 700) + text(ux + 130, uy + 28, "Claude usage · 5 h", 14, GREY)
body += bar(ux + 14, uy + 54, uw - 28, 10, 63)
sx, sy, sw_, sh = span(10, 11)
body += panel((sx, sy, sw_, sh)) + text(sx + 12, sy + 28, "Claude is in front", 17, ORANGE, 700) + text(sx + 12, sy + 54, "Tilt the cap to scroll", 14, GREY)
body += tile(12, "⏏", "3DxWare")
svg("01-claude-idle", body, "Keys 1-6 Claude actions, usage gauge on 7-9, status on 10-11, key 12 hands the device back to 3DxWare.")

# ---- 02 Claude, working ------------------------------------------------------------------------------------------------------------
body = "".join([tile(1, "+", "New chat", "dim"), tile(2, "☰", "Sidebar"), tile(3, "?", "Search", "dim"),
                tile(4, "↑", "Send", "dim"), tile(5, "⧉", "Copy reply", "dim"), tile(6, "■", "Stop", "pressed")])
ux, uy, uw, uh = span(7, 8, 9)
body += panel((ux, uy, uw, uh)) + text(ux + 14, uy + 30, "Claude is working…", 19, ORANGE, 700) + text(ux + 14, uy + 52, "0:42 · reading 6 files", 14, GREY)
body += "".join(rect(ux + 14 + i * 22, uy + 60, 16, 6, ORANGE if i < 6 else "#4d4d4d", 3) for i in range(13))
sx, sy, sw_, sh = span(10, 11)
body += panel((sx, sy, sw_, sh)) + text(sx + 12, sy + 30, "63%", 26, WHITE, 700) + text(sx + 80, sy + 30, "5 h usage", 14, GREY) + bar(sx + 12, sy + 46, sw_ - 24, 8, 63)
body += tile(12, "⏏", "3DxWare")
svg("02-claude-working", body, "While Claude works: Stop lights up, other actions dim, a progress strip shows elapsed time.")

# ---- 03 Usage dashboard ------------------------------------------------------------------------------------------------------------
body = panel((6, 4, 200, 142)) + donut(106, 86, 38, 63, ORANGE, 10) + text(106, 95, "63%", 26, WHITE, 700, "middle") + text(106, 26, "5-hour limit", 14, GREY, 600, "middle")
body += text(106, 140, "resets in 2 h 10 min", 12, GREY2, 400, "middle")
body += panel((214, 4, 420, 142))
body += text(230, 30, "Weekly limit", 14, GREY, 600) + text(620, 30, "21%", 22, WHITE, 700, "end") + bar(230, 40, 390, 10, 21)
days, vals = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"], [30, 55, 20, 70, 40, 0, 0]
for i, (d, v) in enumerate(zip(days, vals)):
    x = 236 + i * 56
    body += rect(x, 124 - v * 0.55, 30, max(v * 0.55, 3), ORANGE if i == 3 else "#666666", 4) + text(x + 15, 140, d, 11, GREY2, 400, "middle")
svg("03-usage-dashboard", body, "Whole-screen view in own mode: 5-hour ring, weekly bar and a small per-day chart. Test numbers.")

# ---- 04 Now playing ----------------------------------------------------------------------------------------------------------------
# The left 312 px belong to the left key block; the right block (x >= 318) holds the transport keys.
body = rect(10, 10, 130, 130, "#4a3b36", 10) + text(75, 92, "♪", 64, ORANGE, 700, "middle")
body += text(154, 40, "Song title goes", 19, WHITE, 700) + text(154, 62, "here and wraps", 19, WHITE, 700) + text(154, 86, "Artist name", 14, GREY)
body += bar(154, 104, 150, 7, 38, WHITE) + text(154, 130, "1:24", 12, GREY2) + text(304, 130, "-2:19", 12, GREY2, 400, "end")
body += tile(4, "⏮", "Previous") + tile(5, "⏯", "Play / pause", "pressed") + tile(6, "⏭", "Next")
body += tile(10, "−", "Volume −") + panel(cell(11)) + text(cell(11)[0] + 50, cell(11)[1] + 36, "62", 28, WHITE, 700, "middle") + text(cell(11)[0] + 50, cell(11)[1] + 58, "volume", 13, GREY, 400, "middle") + tile(12, "+", "Volume +")
svg("04-now-playing", body, "Own mode, front app = Music or Spotify: cover, title, artist, progress on the left block; previous / play / next on keys 4-6, volume on 10-12.")

# ---- 05 Clock and timer ------------------------------------------------------------------------------------------------------------
body = text(24, 84, "14:07", 64, WHITE, 700) + text(26, 116, "Saturday 17 October", 16, GREY)
body += tile(4, "▶", "Start") + tile(5, "❚❚", "Pause") + tile(6, "↺", "Reset")
tx, ty, tw, th = span(10, 11, 12)
body += panel((tx, ty, tw, th)) + text(tx + 18, ty + 42, "25:00", 34, ORANGE, 700) + text(tx + 18, ty + 60, "focus timer", 12, GREY) + bar(tx + 150, ty + 34, 150, 8, 0)
svg("05-clock-timer", body, "Idle screen: big clock and date; a focus timer on the right block with start, pause and reset keys.")

# ---- 06 Notification banner --------------------------------------------------------------------------------------------------------
body = "".join([tile(1, "+", "New chat", "dim"), tile(2, "☰", "Sidebar", "dim"), tile(3, "?", "Search", "dim"),
                tile(4, "↑", "Send", "dim"), tile(5, "⧉", "Copy reply"), tile(6, "■", "Stop", "dim")])
body += rect(6, 78, 628, 68, ORANGE, 10) + text(26, 110, "✓", 34, WHITE, 700) + text(66, 106, "Claude finished", 24, WHITE, 700) + text(66, 130, "The build is ready · press any key to dismiss", 14, "#fbe4dc")
svg("06-notification-banner", body, "A pop-up across the lower half for 3-5 seconds, then back to the previous screen. Copy reply stays active.")

# ---- 07 Hand-back / start ----------------------------------------------------------------------------------------------------------
body = text(320, 58, "3DxWare mode", 30, WHITE, 700, "middle") + text(320, 88, "The official screen is active. Open the menu-bar icon to use the whole screen.", 14, GREY, 400, "middle")
body += rect(210, 104, 220, 34, TILE, 17) + text(320, 127, "Press key 12 to start own mode", 14, ORANGE, 600, "middle")
svg("07-handback", body, "Short screen shown while the device is handed over between 3DxWare and own mode.")
print("wrote", len([f for f in os.listdir(OUT) if f.endswith('.svg')]), "svg files in", OUT)
