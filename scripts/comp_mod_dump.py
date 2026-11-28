"""Dump the blocks of a ProfiLab compiled circuit (comp.mod) with positions,
labels and numeric constants.

The original SL-SS GUI is a ProfiLab-Expert project. Its circuit is a Delphi
component stream: each block is a class name (TBTTrigger, TBTFest, TBTLed, ...),
two int16 coordinates, then properties. Constants and trigger thresholds are
80-bit Delphi Extended floats right after the block's caption string.

Usage: python3 -I scripts/comp_mod_dump.py path/to/comp.mod > out.txt
"""
import re
import struct
import sys

CAPTION = {b"TBTTrigger": b"Trigger", b"TBTFest": b"Festwert"}


def extended(b):
    m = int.from_bytes(b[:8], "little")
    e = int.from_bytes(b[8:10], "little")
    sign = -1 if e & 0x8000 else 1
    e &= 0x7FFF
    if m == 0 and e == 0:
        return 0.0
    return sign * m / 2**63 * 2.0 ** (e - 16383)


def main(path):
    d = open(path, "rb").read()
    hits = [(m.start(), m.group(1)) for m in re.finditer(rb"[\x04-\x20](T[A-Z][A-Za-z0-9_]{2,30})", d)]
    for i, (o, name) in enumerate(hits):
        if name == b"TSegment":
            continue
        end = hits[i + 1][0] if i + 1 < len(hits) else len(d)
        body = d[o:end]
        pos = ""
        if len(body) > 19 and body[len(name) + 3] == 3 and body[len(name) + 6] == 3:
            x = struct.unpack("<H", body[len(name) + 4:len(name) + 6])[0]
            y = struct.unpack("<H", body[len(name) + 7:len(name) + 9])[0]
            pos = f"({x},{y})"
        value = ""
        cap = CAPTION.get(name)
        if cap:
            k = body.find(cap, len(name) + 1)
            if k >= 0:
                p = k + len(cap)
                value = f" = {extended(body[p:p + 10]):g}"
        texts = [s.decode("latin1") for s in re.findall(rb"[\x20-\x7e\xc0-\xff]{3,}", body)]
        texts = [t for t in texts if t not in (name.decode(), "Arial") and not re.fullmatch(r".{0,3}[@(,].?", t)]
        print(f"{o:#07x} {name.decode():16} {pos:14}{value}  {' | '.join(texts[:3])}")


if __name__ == "__main__":
    main(sys.argv[1])
