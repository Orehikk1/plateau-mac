#!/usr/bin/env python3
"""
SL-SS-GUI protocol prototype — read-only, Phase 1 of the Mac port.

Opens the FTDI FT232 serial link to the SL02/SS01 hardware and polls the
same commands SL-SS-GUI itself uses, printing decoded values. No write
commands beyond the read requests below — this never touches Start/Stop,
charge mode, or cutoff settings.

Protocol notes (reverse-engineered from a real capture, see
../porting-segway-battery-app.md and ../protocol-notes/ for the full story):
  - 9600 baud, 8 data bits, no parity, 1 stop bit
  - ASCII command + '\r', semicolon-delimited numeric reply + '=<CMD>\r'
  - R1  -> 14 fields. field[0]=charge mode (0=0.6A/1=2A), field[1]=Laden
           EIN/AUS flag (likely), field[2]=SS-channel-ish value (NOT pack
           voltage while charging - the real charge voltage comes from a
           different source per the official SS01 manual), field[13]=8000
           constant (unconfirmed meaning, possibly rated capacity in mAh).
  - R2  -> 72 fields. fields[15:38] = 23 per-cell voltages (raw units,
           2V-4V per the manual's cell-bar scale - exact scale factor not
           yet calibrated). fields[38:61] = 23 per-cell balance/OK flags.
           fields[61:65] = 4 temperature-ish readings.
  - SSS -> 12 fields. field[1] echoes the last SSW<n> value sent.
  - SSW<n> -> sets some Stromsenke parameter to n (purpose not fully
           confirmed; SL-SS-GUI sends SSW89 continuously during normal
           polling - possibly a keep-alive or fixed config value).
  - M0/M1 -> confirmed: sets charge mode (0.6A / 2A). Device replies "0;"
           or "1;" and that becomes R1 field[0] on the next read.

Auto-detects the FTDI adapter by USB VID:PID (0403:6001) instead of a
hardcoded port - works the same way on macOS and Windows. Falls back to
a manual picker if zero or multiple matches are found.
"""

import sys
import time
import serial
from serial.tools import list_ports

FTDI_VID = 0x0403
FTDI_PID = 0x6001
BAUD = 9600


def find_port():
    candidates = [p for p in list_ports.comports() if p.vid == FTDI_VID and p.pid == FTDI_PID]
    if len(candidates) == 1:
        print(f"Auto-detected FTDI adapter: {candidates[0].device}")
        return candidates[0].device
    if len(candidates) > 1:
        print("Multiple FTDI adapters found:")
    else:
        print("No FTDI adapter auto-detected (VID:PID 0403:6001). Available ports:")
        candidates = list(list_ports.comports())
    if not candidates:
        sys.exit("No serial ports found at all. Is the adapter plugged in?")
    for i, p in enumerate(candidates):
        print(f"  [{i}] {p.device} - {p.description}")
    idx = input("Pick a port index: ").strip()
    return candidates[int(idx)].device


def send_cmd(ser, cmd):
    ser.write((cmd + "\r").encode("ascii"))


def read_line(ser, timeout=2.0):
    """Read until \\r or timeout. SL-SS-GUI's device terminates replies with \\r."""
    deadline = time.time() + timeout
    buf = b""
    while time.time() < deadline:
        chunk = ser.read(ser.in_waiting or 1)
        if chunk:
            buf += chunk
            if b"\r" in buf:
                return buf.decode("latin1").strip()
    return buf.decode("latin1").strip() if buf else None


def parse_r1(line):
    # e.g. '1;1;645;7656;670;680;580;51;0;1;0;0;0;8000;=R1'
    if not line or "=R1" not in line:
        return None
    fields = line.split(";=R1")[0].split(";")
    if len(fields) < 14:
        return None
    return {
        "charge_mode": "2A" if fields[0] == "1" else "0.6A",
        "laden_flag": fields[1],
        "field2_raw": fields[2],
        "field13_raw": fields[13] if len(fields) > 13 else None,
        "raw_fields": fields,
    }


def parse_r2(line):
    # 72 fields: [15:38] = 23 cell voltages (raw), [38:61] = 23 balance flags
    if not line or "=R2" not in line:
        return None
    fields = line.split(";=R2")[0].split(";")
    if len(fields) < 65:
        return None
    cells_raw = fields[15:38]
    balance = fields[38:61]
    temps = fields[61:65]
    return {"cells_raw": cells_raw, "balance": balance, "temps_raw": temps, "raw_fields": fields}


def parse_sss(line):
    if not line or "=SSS" not in line:
        return None
    fields = line.split(";=SSS")[0].split(";")
    if len(fields) < 12:
        return None
    return {"field1_echo": fields[1], "field11": fields[11], "raw_fields": fields}


def main():
    port = find_port()
    ser = serial.Serial(port, BAUD, bytesize=8, parity="N", stopbits=1, timeout=1)
    print(f"Opened {port} @ {BAUD} 8N1. Polling R1/R2/SSS (read-only, no writes beyond these).")
    print("Ctrl+C to stop.\n")

    cycle = 0
    try:
        while True:
            send_cmd(ser, "R1")
            r1 = parse_r1(read_line(ser))
            if r1:
                print(f"[R1] mode={r1['charge_mode']}  laden_flag={r1['laden_flag']}  "
                      f"field2={r1['field2_raw']}  field13={r1['field13_raw']}")

            time.sleep(1)
            send_cmd(ser, "SSS")
            sss = parse_sss(read_line(ser))
            if sss:
                print(f"[SSS] field1_echo={sss['field1_echo']}  field11={sss['field11']}")

            # R2 is the rich 72-field per-cell read - poll it less often, it's
            # the one that showed up rarely (~every 40s) in the real capture too.
            if cycle % 20 == 0:
                time.sleep(1)
                send_cmd(ser, "R2")
                r2 = parse_r2(read_line(ser, timeout=3.0))
                if r2:
                    cells = r2["cells_raw"]
                    print(f"[R2] {len(cells)} cells, raw range {min(cells)}-{max(cells)}  "
                          f"balance_flags={r2['balance'][:5]}...  temps={r2['temps_raw']}")

            cycle += 1
            time.sleep(1)
    except KeyboardInterrupt:
        print("\nStopped.")
    finally:
        ser.close()


if __name__ == "__main__":
    main()
