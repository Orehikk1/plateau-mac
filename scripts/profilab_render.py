"""Render a region of the ProfiLab circuit (comp.mod) as SVG: wires, block
boxes with class, caption and constant, and the author's notes.

Usage: python3 -I scripts/profilab_render.py comp.mod x0 y0 x1 y1 out.svg
"""
import re
import sys
from html import escape

sys.path.insert(0, __file__.rsplit("/", 1)[0])
from profilab_tokens import scopes, extended  # noqa: E402

SHORT = {"TBTJumpTarget": "JT", "TBTJump": "J", "TBTFest": "C", "TBTTrigger": "TRIG", "TBTAdd": "+",
         "TBTSub": "-", "TBTMul": "x", "TBTDiv": "/", "TBTAnd": "AND", "TBTOr": "OR", "TBTLed": "LED",
         "TBTRelais": "REL", "TBTMonoFlop": "MONO", "TBT_Str_Value": "S>V", "TBTStrParts": "PARTS",
         "TBTNumDisplay": "NUM", "TBTDuoLED": "DUO", "TMakro": "MACRO", "TBTPin": "PIN"}


def caption(name, tail):
    strs = [s.decode("latin1") for s in re.findall(rb"\x06([\x01-\x40])", tail) and
            [m.group(2) for m in re.finditer(rb"\x06([\x01-\x60])([\x20-\x7e\xc0-\xff]+)", tail)]]
    val = ""
    for cap in (b"Trigger", b"Festwert"):
        k = tail.find(cap)
        if k >= 0 and name in ("TBTTrigger", "TBTFest"):
            val = f"={extended(tail[k + len(cap):k + len(cap) + 10]):g}"
    strs = [s for s in strs if len(s) > 1 and s not in ("Arial",)]
    return val, strs[:3]


def main(path, x0, y0, x1, y1, out):
    d = open(path, "rb").read()
    top = scopes(d)
    W, H = x1 - x0, y1 - y0
    sc = 1.0
    o = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{x0} {y0} {W} {H}" width="{W*sc:.0f}" height="{H*sc:.0f}" font-family="Menlo" >',
         f'<rect x="{x0}" y="{y0}" width="{W}" height="{H}" fill="white"/>']
    for a, b, c, e in top["segments"]:
        if max(a, c) < x0 or min(a, c) > x1 or max(b, e) < y0 or min(b, e) > y1:
            continue
        o.append(f'<line x1="{a}" y1="{b}" x2="{c}" y2="{e}" stroke="#0a6" stroke-width="3"/>')
    for off, name, head, tail in top["blocks"]:
        if len(head) < 5:
            continue
        bx, by, ni, no = head[1], head[2], head[3], head[4]
        if not (x0 - 200 < bx < x1 and y0 - 200 < by < y1):
            continue
        h = 40 * max(ni, no, 1) + 40
        o.append(f'<rect x="{bx}" y="{by}" width="100" height="{h}" fill="#eef" stroke="#33a" stroke-width="2"/>')
        for k in range(ni):
            o.append(f'<line x1="{bx-40}" y1="{by+40+40*k}" x2="{bx}" y2="{by+40+40*k}" stroke="#a33" stroke-width="2"/>')
        for k in range(no):
            o.append(f'<line x1="{bx+100}" y1="{by+40+40*k}" x2="{bx+140}" y2="{by+40+40*k}" stroke="#a33" stroke-width="2"/>')
        val, strs = caption(name, tail)
        label = SHORT.get(name, name[3:] if name.startswith("TBT") else name[1:])
        o.append(f'<text x="{bx+4}" y="{by+22}" font-size="20" fill="#000">{escape(label)}{escape(val)}</text>')
        for i, s in enumerate(strs[1:2] if name not in ("TBTJump", "TBTJumpTarget") else strs[:1]):
            o.append(f'<text x="{bx+4}" y="{by+44+i*20}" font-size="16" fill="#555">{escape(s[:18])}</text>')
    for off, name, head, tail in top["texts"]:
        if name != "TText":
            continue
        m = re.search(rb"([\x20-\x7e\xc0-\xff]{4,})", tail[30:])
        # text records carry their position as two int16 after the font block
        pos = re.search(rb"\x00\x00\x00\x00\x00\x00(..)(..)", tail)
        if not pos:
            continue
        tx = int.from_bytes(pos.group(1), "little"); ty = int.from_bytes(pos.group(2), "little")
        if x0 < tx < x1 and y0 < ty < y1 and m:
            o.append(f'<text x="{tx}" y="{ty+20}" font-size="18" fill="#c60">{escape(m.group(1).decode("latin1")[:40])}</text>')
    o.append("</svg>")
    open(out, "w").write("\n".join(o))


if __name__ == "__main__":
    a = sys.argv
    main(a[1], int(a[2]), int(a[3]), int(a[4]), int(a[5]), a[6])
