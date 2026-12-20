#!/usr/bin/env python3
"""Scroll lab: a virtual flywheel for the CadMouse, fitted to the MX Master 3S, run on real recordings.

The CadMouse's ratchet wheel stops when the finger leaves it; the MX's wheel free-spins. Measured 2026-12-03 (Chromium):
- the page moves 40 px per macOS "line" (fixedPtDelta) for a non-continuous wheel event, eased over ~150 ms;
- macOS accelerates both mice the same way: ~0.1 line for slow single notches, up to ~9.3 lines when notches come
  less than ~20 ms apart;
- the MX in free spin sends 90-135 events/s on its own; the CadMouse, rolled by hand, reaches 40-55 notches/s in
  strokes of ~8-12 notches.

The flywheel works on page speed, not on notches: a fast stroke (>= MIN_NOTCHES at >= R_ON notches/s) hands the
speed it was scrolling at to a coast that decays exponentially. One stroke coasts briefly (TAU1, it only rounds off
the stop); a stroke that follows within CHAIN is a roll, which keeps the coast going between strokes and coasts
longer (TAU2), like the MX wheel spinning on. A notch the other way stops it dead and does not scroll back.

Usage: uv run --with matplotlib --with numpy flywheel.py RAW.jsonl OUT.png
"""
import json, math, sys
import numpy as np

R_ON, MIN_NOTCHES = 30.0, 5        # a stroke that coasts: at least this many notches at >= R_ON notches/s
GAP = 0.070                        # s without a notch: the stroke has ended (notches in a stroke: 18-45 ms apart)
LONG = 0.25                        # s: a stroke this long is a roll by itself
CHAIN = 0.40                       # s: a new stroke starting this soon after the last one continues the roll
TAU1, TAU2 = 0.10, 0.40            # coast time constant after a single stroke / after a chained roll (s)
V_MAX, V_MIN = 35000.0, 1500.0     # px/s: the MX's top page speed; below V_MIN the coast stops
BRAKE_HOLD = 0.20                  # s after a brake in which notches the other way are swallowed too
EASE = 0.15                        # the browser's ease for a discrete step (s)
DT = 0.004                         # simulation step (s)

# macOS acceleration: lines per notch against the time since the previous notch (both mice, measured).
ACC_T = [0.0, 0.020, 0.030, 0.040, 0.050, 0.065, 0.075, 0.100, 0.120]
ACC_L = [9.35, 9.25, 8.8, 8.2, 7.3, 6.5, 1.2, 1.1, 0.1]
def lines_for_interval(dt):
    return float(np.interp(dt, ACC_T, ACC_L))

def load(path, prefix):
    ev = [json.loads(l) for l in open(path)]
    ev = sorted([e for e in ev if e["device"].startswith(prefix) and not e["oo"]], key=lambda e: e["ts"])
    return [(e["ts"] / 1000.0, 1 if e["fixed"] > 0 else -1, abs(e["fixed"])) for e in ev]

def bursts(notches, gap=0.35):
    out, cur = [], [notches[0]]
    for a, b in zip(notches, notches[1:]):
        if b[0] - a[0] > gap: out.append(cur); cur = [b]
        else: cur.append(b)
    out.append(cur)
    return out

def ease(x):                                   # ease-in-out, like the browser's smooth step
    x = min(max(x, 0.0), 1.0)
    return 4 * x ** 3 if x < 0.5 else 1 - (-2 * x + 2) ** 3 / 2

def page_from_steps(steps, t_end):
    """Page position over time for discrete steps (time, px), each eased over EASE."""
    t = np.arange(0, t_end, DT)
    y = np.zeros_like(t)
    for ts, px in steps:
        y += px * np.array([ease((ti - ts) / EASE) for ti in t])
    return t, y

def raw_page(burst):
    t0 = burst[0][0]
    steps = [(t - t0, s * 40 * fixed) for t, s, fixed in burst]
    return page_from_steps(steps, burst[-1][0] - t0 + 1.2)

def stroke_speed(times, fixed):
    """Page speed (px/s) the stroke was producing: its page px over its duration."""
    if len(times) < 2 or times[-1] <= times[0]: return 0.0
    return 40 * sum(fixed[1:]) / (times[-1] - times[0])

def flywheel_page(burst, brake=True):
    """The CadMouse with a velocity flywheel. Not coasting: real notches step as macOS reports them. A fast stroke that
    ends hands its page speed to a coast; while coasting, same-way notches keep it going (swallowed, speed = max), and
    a notch the other way stops it dead."""
    t0 = burst[0][0]
    t_end = burst[-1][0] - t0 + 2.0
    steps, coast = [], []
    v, d, tau = 0.0, 0, TAU1                   # coast speed (px/s), direction, time constant
    st, sf = [], []                            # the current stroke: times, fixed
    last, last_stroke_end, brake_until, chained = -1.0, -9.0, -1.0, 0
    i, t = 0, 0.0
    while t < t_end:
        if st and t - last > GAP:              # the stroke has ended
            fast = len(st) >= MIN_NOTCHES and (len(st) - 1) / (st[-1] - st[0]) >= R_ON
            if fast:
                v = min(max(v, stroke_speed(st, sf)), V_MAX)
                tau, last_stroke_end = (TAU2 if chained or st[-1] - st[0] > LONG else TAU1), last
            st, sf = [], []
        while i < len(burst) and burst[i][0] - t0 <= t:
            ts, s, fixed = burst[i]; ts -= t0; i += 1
            if brake and ts < brake_until and s != d: continue
            if brake and v > 0 and s != d:
                v, chained, st, sf, brake_until = 0.0, 0, [], [], ts + BRAKE_HOLD    # caught: stop dead
                continue
            if not st and ts - last_stroke_end < CHAIN and s == d: chained += 1
            st.append(ts); sf.append(fixed); last = ts
            if v > 0 and s == d:               # coasting: the finger keeps it spinning, no extra step
                v = min(max(v, stroke_speed(st, sf)), V_MAX)
            else:
                steps.append((ts, s * 40 * fixed))
                if v == 0: d = s
        if v > 0:
            coast.append((t, d * v * DT))
            v *= math.exp(-DT / tau)
            if v < V_MIN: v, chained = 0.0, 0
        t += DT
    tt, y = page_from_steps(steps, t_end)
    yc = np.zeros_like(tt)
    for ts, px in coast: yc[int(round(ts / DT)):] += px
    return tt, y + yc

def speed(t, y):
    k = max(1, int(0.03 / DT))
    v = np.gradient(y, t)
    return np.convolve(v, np.ones(k) / k, mode="same")

if __name__ == "__main__":
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    raw, out = sys.argv[1], sys.argv[2]
    mx, cad = bursts(load(raw, "MX")), bursts(load(raw, "CadMouse"))
    pick = lambda bs, n_min, n_max: max((b for b in bs if n_min <= len(b) <= n_max), key=len)
    cases = [
        ("Long roll: CadMouse 95 notches vs MX free spin", pick(cad, 80, 120), pick(mx, 100, 115)),
        ("One fast stroke: CadMouse ~10 notches vs MX quick swipe", pick(cad, 8, 12), pick(mx, 5, 6)),
        ("Brake: CadMouse rolls down, then notches up", next(b for b in cad if len(b) > 40 and len({s for _, s, _ in b}) == 2), None),
        ("Slow single clicks (no spin)", next(b for b in cad if 4 <= len(b) <= 5 and b[-1][0] - b[0][0] > 0.3), None),
    ]
    fig, axes = plt.subplots(len(cases), 2, figsize=(14, 3.4 * len(cases)), facecolor="#1d1d1f")
    for row, (title, cb, mb) in enumerate(cases):
        series = [("CadMouse as it is (raw)", raw_page(cb), "#ff9f43", "-"),
                  ("CadMouse + flywheel", flywheel_page(cb), "#4cd97b", "-")]
        if "Brake" in title:
            series.append(("flywheel without brake", flywheel_page(cb, brake=False), "#4cd97b", ":"))
        if mb: series.append(("MX Master 3S", raw_page(mb), "#4a9dff", "--"))
        for col, (label_y, f) in enumerate([("page moved (px)", lambda t, y: y), ("page speed (px/s)", speed)]):
            ax = axes[row][col]
            ax.set_facecolor("#2a2a2d")
            for name, (t, y), c, ls in series:
                ax.plot(t, np.abs(f(t, y)) if col else np.abs(y), color=c, ls=ls, lw=1.8, label=name)
            ax.set_title(title if col == 0 else "", color="#ececec", fontsize=10, loc="left")
            ax.set_ylabel(label_y, color="#9a9aa0"); ax.set_xlabel("s", color="#9a9aa0")
            ax.tick_params(colors="#9a9aa0"); [s.set_color("#3a3a3e") for s in ax.spines.values()]
            if col == 0: ax.legend(facecolor="#2a2a2d", labelcolor="#ececec", fontsize=8, loc="upper left")
    fig.tight_layout()
    fig.savefig(out, dpi=110, facecolor=fig.get_facecolor())
    print("wrote", out)
