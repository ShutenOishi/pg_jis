#!/usr/bin/env python3
"""Verify the required notices in a checkout or an extracted release."""
import argparse
from hashlib import sha256
from pathlib import Path

NOTICES = {
    "CPython.txt": "3b2f81fe21d181c499c59a256c8e1968455d6689d269aa85373bfb6af41da3bf",
    "ICU-Data.txt": "f72db45707e93c90c4bf400edfa5d38ce44fe692789e385548e627459c1bf6c9",
    "JIS0208.txt": "cfacf8d0559620b7257949134102b9bfa3ffaeb46049f3fb79b9e4da2194800e",
    "JIS0213-2004.txt": "6c56dbddd7df16911ba4fda37674735abf384f06148b84c69738ad28419bab0f",
    "Unicode-3.0.txt": "e7a93b009565cfce55919a381437ac4db883e9da2126fa28b91d12732bc53d96",
    "Windows-932-2000-NOTICE.txt": "066e79749e2e407b20b1095ca86669ae1876048eac44f9744881157a54f94bcc",
}


def check(root):
    provenance = (root / "DATA-SOURCES.md").read_text(encoding="utf-8")
    if not (root / "LICENSE").is_file():
        raise SystemExit("missing project LICENSE")
    for name, expected in NOTICES.items():
        rel = f"LICENSES/{name}"
        path = root / rel
        if not path.is_file() or sha256(path.read_bytes()).hexdigest() != expected:
            raise SystemExit(f"missing or modified mapping notice: {rel}")
        if rel not in provenance:
            raise SystemExit(f"unreferenced mapping notice: {rel}")
    print(f"PASS: {len(NOTICES)} exact source notices and provenance references")


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("root", nargs="?", type=Path, default=Path(__file__).resolve().parents[1])
    check(p.parse_args().root)
