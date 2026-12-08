#!/usr/bin/env python3
"""Render `glowup preview` output (truecolor ANSI) into README-ready SVG screenshots.

    python3 tools/ansi2svg.py            # writes docs/hero.svg and docs/themes.svg

Glyphs are placed on a fixed cell grid, so alignment survives whatever monospace
font GitHub falls back to. Nerd Font powerline caps are drawn as shapes and the
other private-use icons are swapped for plain Unicode look-alikes.
"""
import html, os, re, subprocess, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCRIPT = os.path.join(ROOT, "glowup.sh")
OUT = os.path.join(ROOT, "docs")
CW, LH, FS = 8.6, 20, 14.2          # cell width, line height, font size (px)
FONT = "'JetBrains Mono','SFMono-Regular',Menlo,Consolas,'Liberation Mono',monospace"
CAP_R, CAP_L = "", ""
ICON_MAP = {"": "⎇", "": "▸", "": "◷", "": "▦", "": "❯", "": "⌂",
            "": "◉", "": "⇄", "": "◆", "": "◆", "": "⤢"}
QUAD = {"▘": "1000", "▝": "0100", "▖": "0010", "▗": "0001", "▀": "1100", "▄": "0011", "▌": "1010", "▐": "0101",
        "▛": "1110", "▜": "1101", "▙": "1011", "▟": "0111", "█": "1111", "▚": "1001", "▞": "0110"}
QUAD = {k: [c == "1" for c in v] for k, v in QUAD.items()}
SGR = re.compile(r"\x1b\[([0-9;]*)m")
OSC = re.compile(r"\x1b\]8;;[^\x1b]*\x1b\\")


def parse(line, fg0, bg0):
    """-> list of (char, fg, bg, bold)"""
    line = OSC.sub("", line)
    cells, fg, bg, bold, i = [], fg0, None, False, 0
    for m in list(SGR.finditer(line)) + [None]:
        end = m.start() if m else len(line)
        for ch in line[i:end]:
            cells.append((ch, fg, bg, bold))
        if not m:
            break
        i = m.end()
        p = [int(x) if x else 0 for x in m.group(1).split(";")] or [0]
        j = 0
        while j < len(p):
            if p[j] == 0: fg, bg, bold = fg0, None, False
            elif p[j] == 1: bold = True
            elif p[j] == 22: bold = False
            elif p[j] in (38, 48) and j + 4 < len(p) and p[j + 1] == 2:
                col = "#%02x%02x%02x" % tuple(p[j + 2:j + 5])
                if p[j] == 38: fg = col
                else: bg = col
                j += 4
            elif p[j] == 39: fg = fg0
            elif p[j] == 49: bg = None
            j += 1
    return cells


def render_lines(lines, x0, y0, fg0):
    """SVG fragments for ANSI lines starting at (x0, y0)."""
    out = []
    for row, line in enumerate(lines):
        cells = parse(line, fg0, None)
        y = y0 + row * LH
        # backgrounds (merged runs)
        col = 0
        while col < len(cells):
            bg = cells[col][2]
            run = col
            while run < len(cells) and cells[run][2] == bg and cells[run][0] not in (CAP_R, CAP_L):
                run += 1
            if bg and run > col:
                out.append(f'<rect x="{x0 + col * CW:.1f}" y="{y:.1f}" width="{(run - col) * CW + 0.6:.1f}" height="{LH}" fill="{bg}"/>')
            col = max(run, col + 1)
        # caps + text
        for col, (ch, fg, bg, bold) in enumerate(cells):
            x = x0 + col * CW
            if ch in (CAP_R, CAP_L):
                if bg: out.append(f'<rect x="{x:.1f}" y="{y:.1f}" width="{CW + 0.6:.1f}" height="{LH}" fill="{bg}"/>')
                r = LH / 2
                if ch == CAP_R:   # half-disc bulging right
                    out.append(f'<path d="M{x:.1f},{y:.1f} a{CW:.1f},{r} 0 0 1 0,{LH} z" fill="{fg}"/>')
                else:
                    out.append(f'<path d="M{x + CW:.1f},{y:.1f} a{CW:.1f},{r} 0 0 0 0,{LH} z" fill="{fg}"/>')
                continue
            if ch in QUAD:   # quadrant blocks (Clawd): draw each filled quarter as a pixel
                for k, (qx, qy) in enumerate(((0, 0), (1, 0), (0, 1), (1, 1))):
                    if QUAD[ch][k]:
                        out.append(f'<rect x="{x + qx * CW / 2:.2f}" y="{y + qy * LH / 2:.2f}" width="{CW / 2 + 0.5:.2f}" height="{LH / 2 + 0.5:.2f}" fill="{fg}" shape-rendering="crispEdges"/>')
                continue
            if ch in "━▰▱":   # bar cells: draw solid blocks so they don't depend on the font
                out.append(f'<rect x="{x:.1f}" y="{y + LH / 2 - 3.5:.1f}" width="{CW + 0.4:.1f}" height="7" fill="{fg}"/>')
                continue
            ch = ICON_MAP.get(ch, ch)
            if ch == " " or (0xE000 <= ord(ch) <= 0xF8FF) or ord(ch) >= 0xF0000:
                continue
            w = ' font-weight="700"' if bold else ""
            out.append(f'<text x="{x + CW / 2:.1f}" y="{y + LH * 0.72:.1f}" fill="{fg}"{w} text-anchor="middle">{html.escape(ch)}</text>')
    return out


def window(x, y, w, h, bg, border, title, title_fg):
    dots = "".join(f'<circle cx="{x + 18 + i * 18}" cy="{y + 16}" r="5.5" fill="{c}"/>'
                   for i, c in enumerate(("#ff5f57", "#febc2e", "#28c840")))
    return [f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="12" fill="{bg}" stroke="{border}" stroke-width="1.2"/>',
            dots,
            f'<text x="{x + w / 2}" y="{y + 20}" fill="{title_fg}" text-anchor="middle" font-size="12.5" opacity="0.85">{html.escape(title)}</text>']


def preview(theme):
    env = dict(os.environ, HOME=tempfile.mkdtemp(prefix="glowup-shot-"), XDG_CONFIG_HOME="")
    env.pop("XDG_CONFIG_HOME")
    raw = subprocess.run(["bash", SCRIPT, "preview", theme], capture_output=True, text=True, env=env).stdout
    return raw.split("\n")


def palette(theme):
    src = open(SCRIPT, encoding="utf-8").read()
    m = re.search(r"^  %s\) LABEL=\"([^\"]+)\"; MODE=(\w+)\n(.*?);;" % re.escape(theme), src, re.S | re.M)
    vals = dict(re.findall(r"(\w+)='(#[0-9a-f]{6})'", m.group(3)))
    vals["LABEL"], vals["MODE"] = m.group(1), m.group(2)
    return vals


def themes():
    src = open(SCRIPT, encoding="utf-8").read()
    return re.search(r'^THEMES="([^"]+)"', src, re.M).group(1).split()


def svg(w, h, body):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}" '
            f'font-family="{FONT}" font-size="{FS}">\n' + "\n".join(body) + "\n</svg>\n")


def hero(theme="rose-pine"):
    p, lines = palette(theme), preview(theme)
    lines = [l for l in lines[3:]]            # drop leading blank + title
    while lines and not lines[-1].strip(): lines.pop()
    cols = max(len(SGR.sub("", OSC.sub("", l))) for l in lines)
    w, h = int(cols * CW + 64), int(len(lines) * LH + 74)
    body = window(8, 8, w - 16, h - 16, p["BG"], p["SURFACE2"], f"glowup · {p['LABEL']}", p["MUTED"])
    body += render_lines(lines, 30, 46, p["FG"])
    return svg(w, h, body)


def gallery(per_row=2):
    ts = themes()
    blocks = []
    for t in ts:
        p, lines = palette(t), preview(t)
        pick = [lines[3], "", lines[6], "", lines[13], lines[14], lines[15], lines[16], lines[17]]   # swatches, tmux bar, Clawd on the status line
        blocks.append((p, pick))
    cols = max(len(SGR.sub("", OSC.sub("", l))) for _, b in blocks for l in b)
    bw, bh, gap = int(cols * CW + 44), int(9 * LH + 62), 18
    rows = (len(blocks) + per_row - 1) // per_row
    W, H = per_row * bw + (per_row + 1) * gap, rows * bh + (rows + 1) * gap
    body = []
    for i, (p, pick) in enumerate(blocks):
        x, y = gap + (i % per_row) * (bw + gap), gap + (i // per_row) * (bh + gap)
        body += window(x, y, bw, bh, p["BG"], p["SURFACE2"], f"{ts[i]} · {p['MODE']}", p["MUTED"])
        body += render_lines(pick, x + 20, y + 38, p["FG"])
    return svg(W, H, body)


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    hero_theme = sys.argv[1] if len(sys.argv) > 1 else "rose-pine"
    open(os.path.join(OUT, "hero.svg"), "w", encoding="utf-8").write(hero(hero_theme))
    open(os.path.join(OUT, "themes.svg"), "w", encoding="utf-8").write(gallery())
    print("wrote docs/hero.svg and docs/themes.svg")
