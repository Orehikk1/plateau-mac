import struct, collections

path = r"C:\Users\SegwayBP\Desktop\COM3 Monitoring Session.spm"
data = open(path, "rb").read()
print("file size:", len(data))

marker = b"C\x00O\x00M\x00\x33\x00"  # "COM3" UTF-16LE
offsets = []
start = 0
while True:
    i = data.find(marker, start)
    if i == -1:
        break
    offsets.append(i)
    start = i + 1  # allow scanning, dedupe later by min-gap

# Dedup: keep only offsets that look like real record starts (i.e., not found
# again a few bytes later due to overlap) -- markers shouldn't overlap since
# they're 8 bytes and records are >=8 bytes apart in practice, but be safe.
clean = []
for o in offsets:
    if not clean or o - clean[-1] >= 8:
        clean.append(o)
offsets = clean
print("record markers found:", len(offsets))

records = []
for idx in range(len(offsets)):
    o = offsets[idx]
    end = offsets[idx+1] if idx+1 < len(offsets) else len(data)
    rec = data[o:end]
    records.append(rec)

print("first record len:", len(records[0]), "last record len:", len(records[-1]))

# Parse fixed prefix fields for each record (skip the very first, atypical one)
func_counter = collections.Counter()
lens = collections.Counter()
parsed = []
for rec in records:
    if len(rec) < 20:
        continue
    counter = struct.unpack_from('<I', rec, 8)[0]
    const1 = struct.unpack_from('<I', rec, 12)[0]
    func = struct.unpack_from('<I', rec, 16)[0]
    func_counter[func] += 1
    lens[len(rec)] += 1
    parsed.append((counter, const1, func, rec))

print(f"\nparsed {len(parsed)} records")
print("\n=== function code histogram ===")
for func, c in func_counter.most_common(30):
    print(f"0x{func:08x}  count={c}")

print("\n=== record length histogram (top 20) ===")
for l, c in lens.most_common(20):
    print(f"len={l:5d}  count={c}")
