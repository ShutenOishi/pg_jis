#!/usr/bin/env python3
"""Compare pinned primary mappings with every cell/code of the reference codecs."""
import argparse
from collections import Counter
from itertools import product
from hashlib import sha256
import json
from pathlib import Path
import platform

from generate_cp932 import data as reference_cp932
from mapping_sources import DIGESTS, FULLWIDTH, LEADS, P2_ROWS, SINGLES, TRAILS, load


def require(condition, text):
    if not condition:
        raise SystemExit(text)


def decode(data, codec):
    try:
        return tuple(map(ord, data.decode(codec, "strict")))
    except UnicodeDecodeError:
        return None


def unicode_hex(word):
    return "+".join(f"U+{u:04X}" for u in word) if word is not None else None


def microsoft_representatives(path, ucm, canonical, preferred):
    raw = path.read_bytes()
    digest = sha256(raw).hexdigest()
    require(digest == "2614cfea35c3c86c41d33198793a84ca44edee3cf0ee0013a61a43fba4ece331",
            "unexpected Microsoft BestFit932 table hash (comparison only)")
    lines = raw.decode("latin-1").split("\n")  # 0x85 in CP932 comments is not a newline
    start = next(i for i, line in enumerate(lines) if line.startswith("WCTABLE"))
    size = int(lines[start].split()[1])
    wc = {}
    for line in lines[start + 1:]:
        row = line.partition(";")[0].split()
        if not row:
            continue
        if row[0] == "ENDCODEPAGE":
            break
        u, encoded = (int(piece, 16) for piece in row)
        require(u not in wc, f"duplicate Microsoft Unicode scalar U+{u:04X}")
        wc[u] = encoded
    require(len(wc) == size == 9486, "unexpected count in Microsoft WCTABLE")
    exact = {u: code for u, code in wc.items()
             if code > 255 and ucm.get(code) == u}
    require(set(exact) == set(canonical) and all(preferred[u] == code for u, code in exact.items()),
            "Microsoft roundtrip representatives no longer match ICU |0")
    return {"sha256": digest, "wctable_rows": size,
            "exact_2byte_matches_to_icu": len(exact),
            "nonroundtripping_2byte_excluded": sum(code > 255 for code in wc.values()) - len(exact),
            "differences_to_pg_jis": sum(canonical[u] != code for u, code in exact.items())}


def audit(directory, microsoft_bestfit=None):
    (original, selected), (ucm, singles, two, preferred, canonical) = load(directory)
    differences = []
    unexpected = []
    jis_counts = {}
    for plane in (0, 1, 2):
        rows = sorted(P2_ROWS) if plane == 2 else range(1, 95)
        codec = "euc_jp" if plane == 0 else "euc_jis_2004"
        prefix = bytes([0x8f]) if plane == 2 else b""
        hits = 0
        for row, cell in product(rows, range(1, 95)):
            key = (plane, (row + 0x20) << 8 | (cell + 0x20))
            source, chosen = original.get(key), selected.get(key)
            ref = decode(prefix + bytes([row + 0xa0, cell + 0xa0]), codec)
            hits += ref is not None
            if source != chosen:
                differences.append({
                    "family": "0208" if plane == 0 else "0213",
                    "plane": plane or None, "row": row, "cell": cell,
                    "source": unicode_hex(source), "pg_jis": unicode_hex(chosen),
                    "reason": "fullwidth Unicode counterpart; ASCII is a separate API option",
                })
            if chosen != ref:
                unexpected.append([key, unicode_hex(chosen), unicode_hex(ref)])
        jis_counts["0208" if plane == 0 else f"0213_plane_{plane}"] = {
            "cells": len(rows) * 94, "assigned": hits,
        }
    require(not unexpected, f"unexpected JIS cells: {unexpected}")
    require(len(differences) == len(FULLWIDTH), "unexpected number of JIS changes")
    require(sum(len(v) == 2 for v in selected.values()) == 25, "unexpected JIS pair count")

    ref_two, ref_canonical = reference_cp932()
    mismatches = [
        [f"{lead:02X}{trail:02X}", x, y]
        for (lead, trail), x, y in zip(product(LEADS, TRAILS), two, ref_two)
        if x != y
    ]
    require(not mismatches, f"unexpected CP932 decode differences: {mismatches}")
    require(canonical == ref_canonical, "unexpected CP932 canonical mapping difference")
    require(all(decode(bytes([b]), "cp932") == (singles[b],) for b in SINGLES),
            "unexpected CP932 single byte difference")

    aliases = Counter(two)
    aliases.pop(0)
    distribution = Counter(aliases.values())
    ucm_differences = []
    for u, selected_code in sorted(canonical.items()):
        default = preferred.get(u)
        if default == selected_code:
            continue
        require(default is not None and ucm.get(default) == ucm[selected_code] == u,
                f"U+{u:04X} has no equal ICU strict decoding")
        require(selected_code >> 8 in (0xed, 0xee) and default >> 8 in (0xfa, 0xfb, 0xfc),
                f"U+{u:04X} falls outside the reviewed duplicate extension regions")
        ucm_differences.append({
            "unicode": f"U+{u:04X}", "pg_jis": f"{selected_code:04X}",
            "icu_default": f"{default:04X}",
            "reason": "same strict Unicode decode; pg_jis keeps the lowest code (NEC duplicate), not the ICU |0 IBM code",
        })
    require(len(ucm_differences) == 373, "unexpected number of UCM preferred-code differences")
    private = sorted((code, v) for code, v in ucm.items() if 0xf0 <= code >> 8 <= 0xf9)
    require(len(private) == 1880 and [v for _, v in private] == list(range(0xe000, 0xe758)),
            "unexpected CP932 EUDC interval")
    result = {
        "inputs_sha256": DIGESTS,
        "reference_python": platform.python_version(),
        "jis": {"grids": jis_counts, "plane_2_outside_grid": (94 - len(P2_ROWS)) * 94,
                "sequence_count": 25, "source_choices": differences, "unexpected": 0},
        "cp932": {"single_bytes_checked": 256, "mapped_singles_including_nul": len(singles),
                  "accepted_single_bytes": len(singles) - 1, "excluded_vendor_singles": ["80", "A0", "FD", "FE", "FF"],
                  "two_byte_grid": len(two), "assigned_two_byte": sum(map(bool, two)),
                  "eudc": len(private), "canonical_two_byte": len(canonical),
                  "alternative_count_distribution": dict(sorted(distribution.items())),
                  "reference_decode_diff": 0, "reference_encode_diff": 0,
                  "icu_default_choices": ucm_differences},
    }
    if microsoft_bestfit is not None:
        result["microsoft_comparison_only"] = microsoft_representatives(microsoft_bestfit, ucm, canonical, preferred)
    return result


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("source_dir", type=Path)
    p.add_argument("--json-report", type=Path, help="write a deterministic per-difference report")
    p.add_argument("--microsoft-bestfit", type=Path, help="pinned WCTABLE, comparison only; never used by generators")
    args = p.parse_args()
    result = audit(args.source_dir, args.microsoft_bestfit)
    if args.json_report:
        args.json_report.write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print("JIS X 0208/0213 source cells: 8,836 + 8,836 + 2,444; 3 explicit choices, zero further differences")
    print("CP932: 256 single-byte values, 11,280 structural two-byte cells, 9,206 double encodings; zero reference differences")
    print("ICU |0 preferred codes: 373 reported aliases with identical strict decode; pg_jis uses the lowest CP932 code")
    if "microsoft_comparison_only" in result:
        print("Microsoft WCTABLE: all 9,206 exact two-byte representatives match ICU |0 (not a native Windows API test)")
