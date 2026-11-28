import struct, datetime

path = r"C:\Users\SegwayBP\Desktop\COM3 Monitoring Session.spm"
out_path = r"C:\Users\SegwayBP\Desktop\com3_transcript_full.txt"
data = open(path, "rb").read()

marker = b"C\x00O\x00M\x00\x33\x00"
offsets = []
start = 0
while True:
    i = data.find(marker, start)
    if i == -1:
        break
    offsets.append(i)
    start = i + 1
clean = []
for o in offsets:
    if not clean or o - clean[-1] >= 8:
        clean.append(o)
offsets = clean

records = []
for idx in range(len(offsets)):
    o = offsets[idx]
    end = offsets[idx+1] if idx+1 < len(offsets) else len(data)
    records.append(data[o:end])

EPOCH_DELTA = 116444736000000000
def ft_str(ft):
    try:
        secs = (ft - EPOCH_DELTA) / 10_000_000
        return datetime.datetime.fromtimestamp(secs, datetime.timezone.utc).strftime("%H:%M:%S.%f")[:-3]
    except Exception:
        return "?"

events = []  # (counter, kind 'TX'/'RX', direction 0/1, ft, byte_or_bytes)
for rec in records[1:]:
    if len(rec) < 64:
        continue
    counter = struct.unpack_from('<I', rec, 8)[0]
    const1 = struct.unpack_from('<I', rec, 12)[0]
    if const1 not in (3, 4):
        continue
    direction = struct.unpack_from('<I', rec, 24)[0]
    ft = struct.unpack_from('<Q', rec, 40)[0]
    payload = rec[64:]
    kind = 'TX' if const1 == 4 else 'RX'
    events.append((counter, kind, direction, ft, payload))

events.sort(key=lambda e: e[0])

# Reconstruct byte streams: for TX, take only UP (direction==1, i.e. completed writes) to avoid
# duplicate DOWN+UP; for RX, take only UP (direction==1, completed reads with actual data).
tx_stream = []
rx_stream = []
timeline = []  # (counter, ft, kind, char)
for counter, kind, direction, ft, payload in events:
    if direction != 1:
        continue  # skip DOWN (request-only, no confirmed data yet)
    if not payload:
        continue
    if kind == 'TX':
        tx_stream.append((counter, ft, payload))
    else:
        rx_stream.append((counter, ft, payload))

with open(out_path, "w", encoding="utf-8") as f:
    f.write("# Reconstructed TX (host->device) and RX (device->host) streams\n")
    f.write(f"# TX completed-write events: {len(tx_stream)}   RX completed-read events: {len(rx_stream)}\n\n")

    f.write("=== TX stream (commands sent), grouped into lines split on CR ===\n")
    line = ""
    line_start_t = None
    for counter, ft, payload in tx_stream:
        if line_start_t is None:
            line_start_t = ft
        line += payload.decode('latin1')
        if b'\r' in payload or b'\n' in payload:
            f.write(f"[{ft_str(line_start_t)}] TX: {line!r}\n")
            line = ""
            line_start_t = None
    if line:
        f.write(f"[{ft_str(line_start_t)}] TX (unterminated): {line!r}\n")

    f.write("\n=== RX stream (responses received), grouped into lines split on CR ===\n")
    line = ""
    line_start_t = None
    for counter, ft, payload in rx_stream:
        if line_start_t is None:
            line_start_t = ft
        line += payload.decode('latin1')
        if b'\r' in payload or b'\n' in payload:
            f.write(f"[{ft_str(line_start_t)}] RX: {line!r}\n")
            line = ""
            line_start_t = None
    if line:
        f.write(f"[{ft_str(line_start_t)}] RX (unterminated, {len(line)} chars): {line!r}\n")

print("wrote", out_path)
print("TX completed events:", len(tx_stream), " RX completed events:", len(rx_stream))
