r"""Decode a whole SL-SS-GUI session on the Windows PC and line it up with the
screenshots, so the original's screen can be compared with this project's
decode without moving any files.

Input: a capture of the serial traffic recorded while SL-SS-GUI ran, and the
folder of screenshots from win_capture.ps1 (named by local time). The capture
is either a USBPcap / Wireshark file (--pcap, .pcap or .pcapng; free) or an
Eltima Serial Port Monitor session (--spm). For testing on the Mac,
--transcript takes a com3_transcript_full.txt instead.

    python -I win_analyze.py --pcap "%USERPROFILE%\Desktop\slss-session\night.pcap" --screens "%USERPROFILE%\Desktop\slss-session\screens"

    python -I win_analyze.py --spm "C:\...\session.spm" --screens "%USERPROFILE%\Desktop\slss-session\screens"

Writes into --out (default: beside the screens folder, "analysis"):
    decoded.csv   one row per R1 / R2 / SSS reply, decoded
    commands.txt  every command the original sent that is not part of its
                  poll, with the time - charge, load, mode and cycle steps
    compare.md    one block per screenshot: our decode at that minute, with
                  blank lines for what the original's screen shows
    summary.md    the numbers to paste back into the Mac session

Decode rules are the ones in PROTOCOL.md (2026-10-17):
    cells      R2[15..37] / 50 V            pack = sum of cells
    temps      R2[61..64] / 8 C, TS R2[8] / 8 C
    word1      SSS 16-bit words; V = (word1 - 466.4) / 3.852
    heatsink   SSS words 2, 3 (raw NTC counts, fall as it heats)
    load       SSS word 4: < 200 running, > 400 off
    R1         [0] mode 1=2A, [1] SL02 engaged, [2] SL02 temp raw,
               [3] present mAh, [9] reanimated, [11] end-of-charge ramp
"""
import argparse
import bisect
import csv
import datetime as dt
import os
import re
import statistics
import struct
import sys

POLL = {"R1", "R2", "SSS", "SSW89"}


# ---------------------------------------------------------------- reading

def read_spm(path):
    """Yields (datetime_local, 'TX'|'RX', line) from an Eltima .spm file.

    The record layout was worked out on 2026-09-04 (scripts/parse_spm.py):
    records start at the UTF-16 port name, +12 is 3 for reads and 4 for
    writes, +24 is 1 for a completed request, +40 is a FILETIME, and the data
    starts at +64.
    """
    data = open(path, "rb").read()
    marker = None
    for port in ("COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9", "COM10", "COM1", "COM2"):
        m = port.encode("utf-16-le")
        if data.count(m) > 100:
            marker = m
            break
    if marker is None:
        sys.exit("No COM port name found in the .spm file")
    offsets, start = [], 0
    while True:
        i = data.find(marker, start)
        if i == -1:
            break
        if not offsets or i - offsets[-1] >= 8:
            offsets.append(i)
        start = i + 1
    events = []
    for k, o in enumerate(offsets[1:], 1):
        end = offsets[k + 1] if k + 1 < len(offsets) else len(data)
        rec = data[o:end]
        if len(rec) < 64:
            continue
        counter = struct.unpack_from("<I", rec, 8)[0]
        kind = struct.unpack_from("<I", rec, 12)[0]
        done = struct.unpack_from("<I", rec, 24)[0]
        ft = struct.unpack_from("<Q", rec, 40)[0]
        if kind not in (3, 4) or done != 1 or len(rec) <= 64:
            continue
        events.append((counter, "TX" if kind == 4 else "RX", ft, rec[64:]))
    events.sort()
    buf = {"TX": "", "RX": ""}
    t0 = {"TX": None, "RX": None}
    for _, kind, ft, payload in events:
        if t0[kind] is None:
            t0[kind] = ft
        buf[kind] += payload.decode("latin1")
        while "\r" in buf[kind]:
            line, buf[kind] = buf[kind].split("\r", 1)
            secs = (t0[kind] - 116444736000000000) / 10_000_000
            yield dt.datetime.fromtimestamp(secs), kind, line.strip("\n")
            t0[kind] = ft if buf[kind] else None


def _pcap_packets(path):
    """Yields (unix_seconds, usbpcap_packet_bytes) from .pcap or .pcapng."""
    data = open(path, "rb").read()
    magic = data[:4]
    if magic in (b"\xd4\xc3\xb2\xa1", b"\x4d\x3c\xb2\xa1"):        # classic pcap, little-endian
        nano = magic == b"\x4d\x3c\xb2\xa1"
        o = 24
        while o + 16 <= len(data):
            sec, frac, cap, _ = struct.unpack_from("<IIII", data, o)
            o += 16
            yield sec + frac / (1e9 if nano else 1e6), data[o:o + cap]
            o += cap
        return
    if magic != b"\x0a\x0d\x0d\x0a":
        sys.exit("Not a pcap or pcapng file")
    o, tsres = 0, {}
    while o + 12 <= len(data):
        btype, blen = struct.unpack_from("<II", data, o)
        if blen < 12:
            break
        if btype == 1:                                   # interface description
            ifid = len(tsres)
            tsres[ifid] = 1e-6
            opt = o + 16
            while opt + 4 <= o + blen - 4:
                code, olen = struct.unpack_from("<HH", data, opt)
                if code == 0:
                    break
                if code == 9 and olen >= 1:              # if_tsresol
                    v = data[opt + 4]
                    tsres[ifid] = 2 ** -(v & 0x7f) if v & 0x80 else 10 ** -v
                opt += 4 + ((olen + 3) & ~3)
        elif btype == 6:                                 # enhanced packet
            ifid, hi, lo, cap = struct.unpack_from("<IIII", data, o + 8)
            yield ((hi << 32) | lo) * tsres.get(ifid, 1e-6), data[o + 28:o + 28 + cap]
        o += blen


def read_pcap(path):
    """Yields (datetime_local, 'TX'|'RX', line) from a USBPcap capture.

    USBPcap captures the whole USB hub, so the FTDI adapter is found by what
    it carries rather than by address: bulk transfers whose payload contains
    a reply tag such as `=R1`. Each packet starts with the USBPcap header
    (its own length in the first two bytes; transfer type at byte 22, 3 =
    bulk; endpoint at byte 21, bit 7 = IN). An FT232R prefixes every 64-byte
    USB packet it sends with two modem-status bytes, stripped here; what the
    host sends has no prefix.
    """
    streams = {}                                         # (device, endpoint) -> [(t, bytes)]
    for t, pkt in _pcap_packets(path):
        if len(pkt) < 27:
            continue
        hlen = struct.unpack_from("<H", pkt, 0)[0]
        device, endpoint, transfer = struct.unpack_from("<H", pkt, 19)[0], pkt[21], pkt[22]
        if transfer != 3 or hlen >= len(pkt):
            continue
        payload = pkt[hlen:]
        if endpoint & 0x80:
            payload = b"".join(payload[i + 2:i + 64] for i in range(0, len(payload), 64))
        if payload:
            streams.setdefault((device, endpoint), []).append((t, payload))
    rx_key = max((k for k in streams if k[1] & 0x80),
                 key=lambda k: sum(p.count(b"=R1") + p.count(b"=SSS") for _, p in streams[k]), default=None)
    if rx_key is None:
        sys.exit("No FTDI traffic found in the capture")
    tx_key = max((k for k in streams if k[0] == rx_key[0] and not k[1] & 0x80),
                 key=lambda k: sum(p.count(b"R1\r") for _, p in streams[k]), default=None)
    out = []
    for kind, key in (("RX", rx_key), ("TX", tx_key)):
        if key is None:
            continue
        buf, t0 = "", None
        for t, payload in streams[key]:
            if t0 is None:
                t0 = t
            buf += payload.decode("latin1")
            while "\r" in buf:
                line, buf = buf.split("\r", 1)
                out.append((dt.datetime.fromtimestamp(t0), kind, line.strip("\n")))
                t0 = t if buf else None
    out.sort(key=lambda x: x[0])
    yield from out


def read_bridge(path):
    """Yields (datetime_local, 'TX'|'RX', line) from a serial_bridge.py log."""
    import json
    buf = {"TX": "", "RX": ""}
    t0 = {"TX": None, "RX": None}
    for raw in open(path, encoding="utf-8"):
        try:
            e = json.loads(raw)
        except ValueError:
            continue
        kind = e["dir"]
        t = dt.datetime.fromisoformat(e["t"].replace("Z", "+00:00")).astimezone().replace(tzinfo=None)
        if t0[kind] is None:
            t0[kind] = t
        buf[kind] += bytes.fromhex(e["hex"]).decode("latin1")
        while "\r" in buf[kind]:
            line, buf[kind] = buf[kind].split("\r", 1)
            yield t0[kind], kind, line.strip("\n")
            t0[kind] = t if buf[kind] else None


def read_transcript(path):
    """Same output from a com3_transcript_full.txt (times there are UTC)."""
    pat = re.compile(r"^\[(\d\d:\d\d:\d\d\.\d+)\] (TX|RX)[^:]*: '(.*)'$")
    day = dt.date(2026, 9, 4)
    for raw in open(path, encoding="utf-8"):
        m = pat.match(raw.strip())
        if not m:
            continue
        t = dt.datetime.combine(day, dt.datetime.strptime(m.group(1), "%H:%M:%S.%f").time())
        yield t, m.group(2), m.group(3).replace("\\r", "").replace("\\n", "")


# ---------------------------------------------------------------- decoding

def ints(fields):
    out = []
    for f in fields:
        try:
            out.append(int(f))
        except ValueError:
            out.append(None)
    return out


def decode(line):
    """Returns (tag, dict) for an R1 / R2 / SSS reply, else None."""
    if "=" not in line:
        return None
    body, tag = line.rsplit("=", 1)
    f = ints([x for x in body.split(";") if x != ""])
    if tag == "R1" and len(f) >= 14:
        return tag, {"mode": "2A" if f[0] == 1 else "0.6A", "engaged": f[1], "sl02_temp_raw": f[2],
                     "mah": f[3], "r1_7": f[7], "reanimated": f[9], "ramp": f[11], "r1_12": f[12]}
    if tag == "R2" and len(f) >= 65 and None not in f[15:38]:
        cells = [c / 50 for c in f[15:38]]
        temps = [t / 8 for t in f[61:65] if t is not None]
        return tag, {"pack_v": round(sum(cells), 2), "cell_min": min(cells), "cell_max": max(cells),
                     "cell_min_no": cells.index(min(cells)) + 1, "cell_max_no": cells.index(max(cells)) + 1,
                     "spread": round(max(cells) - min(cells), 3), "cells": cells,
                     "temps_c": temps, "ts_c": (f[8] / 8) if f[8] is not None else None,
                     "flags": "".join(str(x) for x in f[38:61])}
    if tag == "SSS" and len(f) >= 12 and None not in f[:12]:
        w = [f[i] * 256 + f[i + 1] for i in range(0, 12, 2)]
        v = (w[1] - 466.4) / 3.852
        return tag, {"words": w, "w1_v": round(v, 2) if 40 <= v <= 100 else None,
                     "heatsink_w2": w[2], "heatsink_w3": w[3],
                     "load": "on" if w[4] < 200 else ("off" if w[4] > 400 else "?")}
    return None


# ---------------------------------------------------------------- main

def main():
    ap = argparse.ArgumentParser()
    src = ap.add_mutually_exclusive_group(required=True)
    src.add_argument("--spm")
    src.add_argument("--pcap")
    src.add_argument("--bridge")
    src.add_argument("--transcript")
    ap.add_argument("--screens", default="")
    ap.add_argument("--out", default="")
    a = ap.parse_args()
    out = a.out or os.path.join(os.path.dirname(os.path.abspath(a.screens or ".")) or ".", "analysis")
    os.makedirs(out, exist_ok=True)

    stream = (read_spm(a.spm) if a.spm else read_pcap(a.pcap) if a.pcap
              else read_bridge(a.bridge) if a.bridge else read_transcript(a.transcript))
    rows, commands = [], []
    for t, kind, line in stream:
        if kind == "TX":
            cmd = line.strip()
            if cmd and cmd not in POLL:
                commands.append((t, cmd))
            continue
        d = decode(line)
        if d:
            rows.append((t, d[0], d[1], line))
    if not rows:
        sys.exit("No R1/R2/SSS replies decoded")

    # decoded.csv
    with open(os.path.join(out, "decoded.csv"), "w", newline="", encoding="utf-8") as fh:
        w = csv.writer(fh)
        w.writerow(["time", "tag", "decoded", "raw"])
        for t, tag, d, raw in rows:
            w.writerow([t.isoformat(timespec="seconds"), tag,
                        {k: v for k, v in d.items() if k not in ("cells",)}, raw])

    # commands.txt
    with open(os.path.join(out, "commands.txt"), "w", encoding="utf-8") as fh:
        for t, c in commands:
            fh.write(f"{t:%Y-%m-%d %H:%M:%S}  {c}\n")

    by = {tag: [(t, d) for t, g, d, _ in rows if g == tag] for tag in ("R1", "R2", "SSS")}
    times = {tag: [t for t, _ in by[tag]] for tag in by}

    def nearest(tag, t, within=90):
        ts = times[tag]
        if not ts:
            return None
        i = bisect.bisect_left(ts, t)
        best = min((j for j in (i - 1, i) if 0 <= j < len(ts)), key=lambda j: abs((ts[j] - t).total_seconds()))
        return by[tag][best][1] if abs((ts[best] - t).total_seconds()) <= within else None

    # compare.md
    shots = []
    if a.screens and os.path.isdir(a.screens):
        for n in sorted(os.listdir(a.screens)):
            m = re.match(r"(\d{4}-\d\d-\d\d)_(\d\d)-(\d\d)-(\d\d)\.png$", n)
            if m:
                shots.append((dt.datetime.strptime(f"{m.group(1)} {m.group(2)}:{m.group(3)}:{m.group(4)}",
                                                   "%Y-%m-%d %H:%M:%S"), n))
    with open(os.path.join(out, "compare.md"), "w", encoding="utf-8") as fh:
        fh.write("# Our decode at each screenshot\n\nFill the `his:` lines from the screenshot. "
                 "Leave a line empty if that value is not on screen.\n\n")
        for t, n in shots:
            r1, r2, s = nearest("R1", t), nearest("R2", t), nearest("SSS", t)
            fh.write(f"## {n}\n\n")
            if r2:
                fh.write(f"- pack (cell sum): {r2['pack_v']:.2f} V   his: \n")
                fh.write(f"- lowest cell: C{r2['cell_min_no']:02d} {r2['cell_min']:.2f} V, highest C{r2['cell_max_no']:02d} "
                         f"{r2['cell_max']:.2f} V, spread {r2['spread']:.3f} V   his Zellen Differenz: \n")
                fh.write(f"- pack temps T1-T4: {', '.join(f'{x:.1f}' for x in r2['temps_c'])} C, TS {r2['ts_c']} C   his Akku Temperatur: \n")
            if s:
                fh.write(f"- pack (SSS word 1): {s['w1_v']} V   load {s['load']}\n")
                fh.write(f"- heatsink raw w2 {s['heatsink_w2']}, w3 {s['heatsink_w3']}   his Temperatur der Stromsenke: \n")
            if r1:
                fh.write(f"- R1: mode {r1['mode']}, SL02 engaged {r1['engaged']}, mAh {r1['mah']}, "
                         f"ramp {r1['ramp']}, SL02 temp raw {r1['sl02_temp_raw']}   his SL02 Temp: \n")
            fh.write("- his Ah / Wh / % / range i2 / range x2: \n- his key bars (0-8): \n- page on screen: \n\n")

    # summary.md
    s_v = [(t, d["w1_v"]) for t, d in by["SSS"] if d["w1_v"]]
    errs = []
    for t, d in by["R2"]:
        s = nearest("SSS", t, within=3)
        if s and s["w1_v"]:
            errs.append(s["w1_v"] - d["pack_v"])
    loads = [(t, d["load"]) for t, d in by["SSS"]]
    changes = [(t, st) for k, (t, st) in enumerate(loads) if k == 0 or st != loads[k - 1][1]]
    ramps = [(t, d["ramp"]) for t, d in by["R1"] if d["ramp"]]
    ramp_ends = [t for t, r in ramps if r >= 3000]
    first, last = rows[0][0], rows[-1][0]
    with open(os.path.join(out, "summary.md"), "w", encoding="utf-8") as fh:
        fh.write(f"# Session summary\n\nSpan {first:%Y-%m-%d %H:%M:%S} to {last:%H:%M:%S}, "
                 f"{len(by['R1'])} R1, {len(by['R2'])} R2, {len(by['SSS'])} SSS, {len(commands)} other commands, "
                 f"{len(shots)} screenshots.\n\n")
        r2s = times["R2"]
        if len(r2s) > 1:
            gaps = [(b - c).total_seconds() for c, b in zip(r2s, r2s[1:])]
            fh.write(f"R2 interval: median {statistics.median(gaps):.0f} s\n\n")
        if errs:
            fh.write(f"Word 1 vs cell sum: n {len(errs)}, mean {statistics.mean(errs):+.2f} V, "
                     f"sd {statistics.pstdev(errs):.2f} V, max |err| {max(map(abs, errs)):.2f} V\n\n")
        else:
            fh.write(f"Word 1: {len(s_v)} SSS frames with a valid voltage (no R2 within 3 s to compare)\n\n")
        fh.write("Load state changes (SSS word 4):\n")
        for t, st in changes:
            fh.write(f"- {t:%H:%M:%S} load {st}\n")
        on = [t for t, st in changes if st == "on"]
        off = [t for t, st in changes if st == "off"]
        for t_on in on:
            t_off = next((x for x in off if x > t_on), None)
            if t_off:
                h = (t_off - t_on).total_seconds() / 3600
                fh.write(f"  - run {t_on:%H:%M:%S}-{t_off:%H:%M:%S}: {h * 60:.1f} min, {2.0 * h:.3f} Ah at 2 A\n")
        fh.write(f"\nEnd-of-charge ramp R1[11]: {len(ramps)} frames above 0, reached 3000 at "
                 f"{', '.join(f'{t:%H:%M:%S}' for t in ramp_ends[:5]) or 'never'}\n\n")
        fh.write("Commands the original sent outside its poll (first 60):\n")
        for t, c in commands[:60]:
            fh.write(f"- {t:%H:%M:%S} {c}\n")
        fh.write("\nAfter compare.md is filled in, add here: for each compared quantity, his value minus ours "
                 "(mean and largest), and the heatsink pairs (his C against w2).\n")
    print(f"wrote {out}: {len(rows)} replies, {len(commands)} commands, {len(shots)} screenshots")


if __name__ == "__main__":
    main()
