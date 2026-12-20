"""Load immutable primary mapping inputs; no download or implicit aliases."""
from collections import Counter
from hashlib import sha256
from pathlib import Path

# URLs, exact byte digests, and licenses are described in DATA-SOURCES.md.
DIGESTS = {
    "JIS0208.TXT": "1c571870457f19c97720631fa83ee491549a96ba1436da1296786a67d8632e87",
    "jisx0213-2004-std.txt": "41c9b4c9221162a94cfa5a87016256c42321a8a4f81c852034564e67eab46446",
    "windows-932-2000.ucm": "b7621da11329ad22ed35bf0996568b714d5543597fb04de9f16b3b848898aeea",
}
P2_ROWS = {1, 3, 4, 5, 8, 12, 13, 14, 15, *range(78, 95)}
LEADS = (*range(0x81, 0xa0), *range(0xe0, 0xfd))
TRAILS = (*range(0x40, 0x7f), *range(0x80, 0xfd))
SINGLES = (*range(0x80), *range(0xa1, 0xe0))
# Preserve the documented fullwidth mapping in each JIS profile, not the
# ASCII scalar in the archival source. Keys use (plane, GL row+cell).
FULLWIDTH = {(0, 0x2140): (0x5c, 0xff3c),
             (1, 0x2140): (0x5c, 0xff3c),
             (1, 0x2232): (0x7e, 0xff5e)}

def read_source(directory, name):
    raw = (directory / name).read_bytes()
    actual = sha256(raw).hexdigest()
    if actual != DIGESTS[name]:
        raise ValueError(f"{name}: SHA-256 {actual} != {DIGESTS[name]}; unreviewed mapping")
    return raw.decode("utf-8")

def meaningful(source):
    for line in source.splitlines():
        clean = line.partition("#")[0].split()
        if clean:
            yield clean

def scalar(code):
    if not (0 <= code <= 0x10ffff and not 0xd800 <= code <= 0xdfff):
        raise ValueError(f"not a Unicode scalar: U+{code:04X}")
    return code

def store_cell(cells, plane, code, chars):
    row, cell = code >> 8, code & 0xff
    if not (0x21 <= row <= 0x7e and 0x21 <= cell <= 0x7e):
        raise ValueError(f"invalid GL cell: {plane}-{code:04X}")
    if plane == 2 and row - 0x20 not in P2_ROWS:
        raise ValueError(f"out-of-plane-2 cell: {code:04X}")
    key = (plane, code)
    if key in cells or len(chars) not in (1, 2) or (len(chars) == 2 and plane != 1):
        raise ValueError(f"duplicate or invalid JIS mapping: {key}")
    cells[key] = tuple(map(scalar, chars))

def read_jis(directory):
    original = {}
    for _, gl, unicode in meaningful(read_source(directory, "JIS0208.TXT")):
        store_cell(original, 0, int(gl, 16), (int(unicode, 16),))
    for row in meaningful(read_source(directory, "jisx0213-2004-std.txt")):
        section, gl = row[0].split("-")
        plane = {"3": 1, "4": 2}[section]
        if len(row) == 1:  # source explicitly marks this cell reserved
            continue
        chars = tuple(int(x, 16) for x in row[1].removeprefix("U+").split("+"))
        store_cell(original, plane, int(gl, 16), chars)

    counts = Counter(plane for plane, _ in original)
    if counts != {0: 6879, 1: 8797, 2: 2436}:
        raise ValueError(f"unexpected JIS assignments: {counts}")
    chosen = dict(original)
    for key, (old, new) in FULLWIDTH.items():
        if chosen[key] != (old,):
            raise ValueError(f"compatibility exception no longer matches source: {key}")
        chosen[key] = (new,)
    return original, chosen

def read_ucm(directory):
    source = read_source(directory, "windows-932-2000.ucm")
    entries = source.split("\nCHARMAP\n", 1)[1].split("\nEND CHARMAP", 1)[0]
    raw, preferred = {}, {}
    for s, hexbytes, flag in meaningful(entries):
        if flag not in ("|0", "|1", "|2", "|3"):
            raise ValueError(f"unexpected UCM precision: {flag}")
        if flag not in ("|0", "|3"):
            continue  # forward fallbacks and replacement are not reversible
        u = scalar(int(s[2:-1], 16))
        octets = bytes.fromhex(hexbytes.replace("\\x", ""))
        if len(octets) not in (1, 2):
            raise ValueError(f"unexpected UCM length: {octets.hex()}")
        code = int.from_bytes(octets, "big")
        if code in raw and raw[code] != u:
            raise ValueError(f"ambiguous strict UCM decode: {code:04X}")
        raw[code] = u
        if flag == "|0":
            if u in preferred and preferred[u] != code:
                raise ValueError(f"multiple UCM |0 choices: U+{u:04X}")
            preferred[u] = code
    singles = {code: raw[code] for code in SINGLES}
    if singles != {code: code if code < 0x80 else 0xff61 + code - 0xa1 for code in SINGLES}:
        raise ValueError("UCM single-byte class no longer matches the contract")
    excluded = {code for code in raw if code <= 0xff and code not in singles}
    if excluded != {0x80, 0xa0, 0xfd, 0xfe, 0xff}:
        raise ValueError(f"unexpected single-byte exclusions: {excluded}")
    two = [raw.get(a << 8 | b, 0) for a in LEADS for b in TRAILS]
    if sum(map(bool, two)) != 9604:
        raise ValueError("unexpected count of CP932 codewords")
    if sum(code > 0xff for code in raw) != 9604:
        raise ValueError("UCM double-byte entries outside the reviewed ranges")
    if any(u in singles.values() for u in set(two) - {0}):
        raise ValueError("a double-byte CP932 entry reuses a single-byte scalar")

    canonical = {}
    for code in sorted(code for code in raw if code > 0xff):
        canonical.setdefault(raw[code], code)
    if len(canonical) != 9206:
        raise ValueError("unexpected count of CP932 canonical double codes")
    return raw, singles, two, preferred, canonical

def load(directory):
    return read_jis(directory), read_ucm(directory)
