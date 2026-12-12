#!/usr/bin/env python3
"""Render each Clawd animation from the real status line into docs/clawd/*.gif.

    python3 tools/clawd2gif.py

Runs the status line that glowup.sh writes, with a fake clock, one frame per second,
and draws block glyphs as exact rectangles so the sprite looks the same as in a terminal.
"""
import json, os, re, subprocess, sys, tempfile
from PIL import Image, ImageDraw, ImageFont

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from ansi2svg import QUAD, ROOT, parse  # noqa: E402

OUT = os.path.join(ROOT, "docs", "clawd")
FONT = "/usr/share/fonts/adwaita-mono-fonts/AdwaitaMono-Regular.ttf"
BG, FG = "#1f1f28", "#dcd7ba"            # kanagawa
CW, LH, PAD, COLS, ROWS = 12, 26, 10, 44, 3
SID = "abc"                               # idle routine order depends on len(SID)
T0 = 1_800_000_000 - 1_800_000_000 % 60  # any minute boundary


def statusline():
    src = open(os.path.join(ROOT, "glowup.sh"), encoding="utf-8").read()
    body = re.search(r"write_statusline\(\) \{.*?<<'EOF'\n(.*?)\nEOF\n", src, re.S).group(1)
    return body.replace("t=$NOW", "t=${FT:-$NOW}")   # fake clock


def frames(script, tmp, state, ts, age=None, extra=None):
    """ANSI rows of Clawd (top mode) at each fake time in ts; age = seconds since the state was set."""
    cache = os.path.join(tmp, "cache", "glowup", "claude"); os.makedirs(cache, exist_ok=True)
    f = os.path.join(cache, SID)
    out = []
    for t in ts:
        if state:
            open(f, "w").write(state)
            set_at = ts[0] - age if age is not None else t
            os.utime(f, (set_at, set_at))
        elif os.path.exists(f):
            os.remove(f)
        env = dict(os.environ, FT=str(t), COLUMNS="120", XDG_CACHE_HOME=os.path.join(tmp, "cache"),
                   XDG_CONFIG_HOME=os.path.join(tmp, "cfg"))
        inp = json.dumps({"session_id": SID, "model": {"display_name": "Opus"}, "workspace": {"current_dir": "/tmp"}, **(extra or {})})
        res = subprocess.run(["bash", script], input=inp, capture_output=True, text=True, env=env, check=True)
        out.append(res.stdout.split("\n")[:ROWS])
    return out


def draw(rows, font):
    img = Image.new("RGB", (PAD * 2 + COLS * CW, PAD * 2 + ROWS * LH), BG)
    d = ImageDraw.Draw(img)
    for r, line in enumerate(rows):
        for c, (ch, fg, bg, _bold) in enumerate(parse(line, FG, None)[:COLS]):
            x, y = PAD + c * CW, PAD + r * LH
            if bg: d.rectangle([x, y, x + CW - 1, y + LH - 1], fill=bg)
            if ch in QUAD:   # quadrants: upper-left, upper-right, lower-left, lower-right
                for q, on in enumerate(QUAD[ch]):
                    if on:
                        qx, qy = x + (q % 2) * CW // 2, y + (q // 2) * LH // 2
                        d.rectangle([qx, qy, qx + CW // 2 - 1, qy + LH // 2 - 1], fill=fg)
            elif ch != " ":
                d.text((x + CW / 2, y + LH / 2), ch, font=font, fill=fg, anchor="mm")
    return img


def idle_start(routine):
    """First fake second of an idle routine: odd 30s slots smoke, even ones rotate the other five."""
    t = T0
    while True:
        smoke = t // 30 % 2 == 1
        if (routine == "smoke" and smoke) or (not smoke and (t // 60 * 7 + len(SID)) % 5 == routine):
            return t
        t += 30


def main():
    font = ImageFont.truetype(FONT, 17)
    os.makedirs(OUT, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        script = os.path.join(tmp, "statusline.sh"); open(script, "w").write(statusline())
        r = lambda start, n: list(range(start, start + n))
        anims = {   # name: (state, fake seconds, seconds since the state was set[, extra status-line JSON])
            "working": ("working", r(T0, 60), None),          # march, run, skip: 20s each
            "waiting": ("waiting", r(T0, 6), None),
            "done": ("done", r(T0, 8), 0),
            "nap": ("done", r(T0, 6), 600),
            "stroll": ("done", r(idle_start(0), 20), 60),
            "dance": ("done", r(idle_start(1), 8), 60),
            "jacks": ("done", r(idle_start(2), 6), 60),
            "wave": ("done", r(idle_start(3), 6), 60),
            "smoke": ("done", r(idle_start("smoke"), 12), 60),
            "recharge": ("done", r(T0, 8), 60, {"context_window": {"used_percentage": 93}}),
            "dead": ("done", r(T0, 8), 60, {"rate_limits": {"five_hour": {"used_percentage": 100}}}),
        }
        for name, (state, ts, age, *extra) in anims.items():
            imgs = [draw(rows, font) for rows in frames(script, tmp, state, ts, age, *extra)]
            path = os.path.join(OUT, f"{name}.gif")
            imgs[0].save(path, save_all=True, append_images=imgs[1:], duration=600, loop=0, optimize=True)
            print(f"{path}  ({len(imgs)} frames)")


if __name__ == "__main__":
    main()
