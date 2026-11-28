"""Build wire nets for the top sheet of a ProfiLab circuit and report what
each net connects. Pin rule (fits the data): input k of a block at
(x - 40, y + 40 (k + 1)); outputs on the right edge at the same rows.
"""
import collections
import sys

sys.path.insert(0, __file__.rsplit("/", 1)[0])
from profilab_tokens import scopes  # noqa: E402


class UF:
    def __init__(self): self.p = {}
    def f(self, a):
        self.p.setdefault(a, a)
        while self.p[a] != a:
            self.p[a] = self.p[self.p[a]]; a = self.p[a]
        return a
    def u(self, a, b): self.p[self.f(a)] = self.f(b)


def build(path):
    d = open(path, "rb").read()
    top = scopes(d)
    segs = top["segments"]
    uf = UF()
    for x1, y1, x2, y2 in segs:
        uf.u((x1, y1), (x2, y2))
    # T-junctions: an endpoint lying inside another segment
    ends = {(x1, y1) for x1, y1, _, _ in segs} | {(x2, y2) for _, _, x2, y2 in segs}
    byx = collections.defaultdict(list); byy = collections.defaultdict(list)
    for s in segs:
        x1, y1, x2, y2 = s
        if x1 == x2: byx[x1].append(s)
        if y1 == y2: byy[y1].append(s)
    def on_seg(p):
        x, y = p
        for s in byx.get(x, []):
            if min(s[1], s[3]) <= y <= max(s[1], s[3]): return s
        for s in byy.get(y, []):
            if min(s[0], s[2]) <= x <= max(s[0], s[2]): return s
        return None
    for p in ends:
        s = on_seg(p)
        if s: uf.u(p, (s[0], s[1]))
    return top, uf, on_seg


def inputs_on(top, uf, on_seg):
    """Map net root -> list of (class, (x,y), input index, caption)."""
    m = collections.defaultdict(list)
    for off, name, head, tail in top["blocks"]:
        if len(head) < 5: continue
        bx, by, ni = head[1], head[2], head[3]
        for k in range(ni):
            p = (bx - 40, by + 40 * (k + 1))
            s = on_seg(p)
            key = uf.f(p) if (p in uf.p or s) else None
            if s and p not in uf.p: key = uf.f((s[0], s[1]))
            if key is not None:
                m[key].append((name, (bx, by), k, off))
    return m
