"""Tokenizer for ProfiLab-Expert compiled circuits (comp.mod).

The file is a flat stream of Delphi-style tagged values:
  02 int8, 03 int16, 04 int32, 05 extended (10 bytes), 06 short string,
  07 ident?, 08 False, 09 True, 0C long string.
A block starts with a short string holding its class name (TBT..., TSegment,
TText, TMakro, ...). Everything up to the next class-name string is that
block's property values, in a fixed order per class.
"""
import struct


def extended(b):
    m = int.from_bytes(b[:8], "little")
    e = int.from_bytes(b[8:10], "little")
    sign = -1 if e & 0x8000 else 1
    e &= 0x7FFF
    if m == 0 and e == 0:
        return 0.0
    try:
        return sign * m / 2**63 * 2.0 ** (e - 16383)
    except OverflowError:
        return float("nan")


def tokens(d, start=0):
    i = start
    n = len(d)
    while i < n:
        t = d[i]
        if t == 2:
            yield i, "i", struct.unpack("<b", d[i + 1:i + 2])[0]; i += 2
        elif t == 3:
            yield i, "i", struct.unpack("<h", d[i + 1:i + 3])[0]; i += 3
        elif t == 4:
            yield i, "i", struct.unpack("<i", d[i + 1:i + 5])[0]; i += 5
        elif t == 5:
            yield i, "f", extended(d[i + 1:i + 11]); i += 11
        elif t in (6, 7):
            L = d[i + 1]
            yield i, "s", d[i + 2:i + 2 + L].decode("latin1"); i += 2 + L
        elif t == 8:
            yield i, "b", False; i += 1
        elif t == 9:
            yield i, "b", True; i += 1
        elif t == 0x0C:
            L = struct.unpack("<i", d[i + 1:i + 5])[0]
            yield i, "s", d[i + 5:i + 5 + L].decode("latin1"); i += 5 + L
        else:
            yield i, "?", t; i += 1


def blocks(d):
    """Group tokens into (offset, class, [values]) records."""
    cur = None
    for off, kind, v in tokens(d):
        if kind == "s" and len(v) > 2 and v[0] == "T" and v[1:2].isupper() and v.isidentifier():
            if cur:
                yield cur
            cur = (off, v, [])
        elif cur:
            cur[2].append((kind, v))
    if cur:
        yield cur


import re as _re

_CLASS = _re.compile(rb"\x06([\x04-\x20])(T[A-Z][A-Za-z0-9_]{1,30})")


def records(d):
    """(offset, class, head) for every block: head is the run of tagged
    integers/bools right after the class name (position, pin counts...),
    stopping at the first string or untagged byte."""
    hits = [(m.start(), m.group(2).decode()) for m in _CLASS.finditer(d) if m.group(1)[0] == len(m.group(2))]
    for k, (o, name) in enumerate(hits):
        end = hits[k + 1][0] if k + 1 < len(hits) else len(d)
        i = o + 2 + len(name)
        head = []
        while i < end:
            t = d[i]
            if t == 2: head.append(struct.unpack("<b", d[i+1:i+2])[0]); i += 2
            elif t == 3: head.append(struct.unpack("<h", d[i+1:i+3])[0]); i += 3
            elif t == 4: head.append(struct.unpack("<i", d[i+1:i+5])[0]); i += 5
            elif t == 8: head.append(False); i += 1
            elif t == 9: head.append(True); i += 1
            else: break
        yield o, name, head, d[i:end]


def scopes(d):
    """Split the record list into sheets. A TMakro record is followed inline
    by its own contents, which end with its last pin: a macro with n inputs
    and m outputs holds exactly n + m TBTPin records. Nested macros recurse.

    Returns the top sheet as a dict: {"blocks": [...], "segments": [...],
    "macros": [(record, sheet), ...]}.
    """
    rs = list(records(d))
    pos = 0

    def sheet(pins_needed):
        nonlocal pos
        out = {"blocks": [], "segments": [], "macros": [], "texts": []}
        pins = 0
        while pos < len(rs):
            rec = rs[pos]
            o, name, head, tail = rec
            pos += 1
            if name == "TSegment":
                if len(head) >= 5:
                    out["segments"].append(tuple(head[1:5]))
            elif name == "TMakro":
                n_in, n_out = head[3], head[4]
                inner = sheet(n_in + n_out)
                out["macros"].append((rec, inner))
                out["blocks"].append(rec)
            elif name in ("TText", "TBeschriftung", "TFlaeche", "TRahmen", "TSkale", "TLogo"):
                out["texts"].append(rec)
            else:
                out["blocks"].append(rec)
                if name == "TBTPin":
                    pins += 1
                    if pins_needed is not None and pins >= pins_needed:
                        return out
        return out

    return sheet(None)
