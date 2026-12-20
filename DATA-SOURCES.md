# Mapping sources and reproducibility

`pg_jis` uses Unicode mappings for JIS repertoire checks and strict CP932
conversion. These are a defined compatibility profile, not a claim that a
JIS standard prescribes a universal Unicode scalar or that every version
of Windows, ICU, glibc, or another converter has the same policy. No
normalization, transliteration, or best-fit substitution is applied.

A normal build uses the four checked-in derived headers and needs neither
Python nor mapping downloads. The reproducible primary-source path is
offline once the following three exact inputs have been obtained.

| Input and scope | Fixed source and SHA-256 | Applicable notice |
| --- | --- | --- |
| JIS X 0208:1990, `JIS0208.TXT` table 2.0 (2015-12-02 header; mapping Unicode 1.1), `jis_tables.h` | [Unicode mapping archive](https://www.unicode.org/Public/MAPPINGS/OBSOLETE/EASTASIA/JIS/JIS0208.TXT), `1c571870457f19c97720631fa83ee491549a96ba1436da1296786a67d8632e87` | The file retains © 2015 Unicode, Inc. and links to its terms. [Unicode Terms 3.3](https://www.unicode.org/copyright.html) covers computer data under `/Public/` under Unicode License v3 unless a special condition is identified. This file is a mapping reference, not the JIS standard itself. Keep [the source notice](LICENSES/JIS0208.txt) and [Unicode License v3](LICENSES/Unicode-3.0.txt) with the derived data or its documentation. |
| JIS X 0213:2004, table dated 2004-07-07, `jis_tables.h` | [Mapping tables at CPython 3.12.16 commit 2c2462af](https://github.com/python/cpython/blob/2c2462afc5d978d31f3d073001fc202d269917ff/Tools/unicode/python-mappings/jisx0213-2004-std.txt), `41c9b4c9221162a94cfa5a87016256c42321a8a4f81c852034564e67eab46446` | The original file grants use, modification and distribution. Keep [both original copyright notices and the permission](LICENSES/JIS0213-2004.txt). |
| CP932, `windows-932-2000.ucm` table 1.0 (2002-12-03), `jis_tables.h` CP932 flags and `cp932_decoded.h` / `cp932_scalars.h` / `cp932_encoded.h` | [Unicode ICU Data commit 6eac2f4d](https://github.com/unicode-org/icu-data/blob/6eac2f4d349d9f4a0825103bb41845d8e5ab7add/charset/data/ucm/windows-932-2000.ucm), `b7621da11329ad22ed35bf0996568b714d5543597fb04de9f16b3b848898aeea` | [ICU Data repository terms](https://github.com/unicode-org/icu-data/blob/6eac2f4d349d9f4a0825103bb41845d8e5ab7add/README.md#copyright--licenses) point to Unicode License v3. Keep [that exact license](LICENSES/ICU-Data.txt) and [the input's IBM and others notice](LICENSES/Windows-932-2000-NOTICE.txt). The table was measured on Windows 2000 IMultiLanguage 5.50.4522.1800. It is not proof of modern Windows API output. |

The primary files are **not bundled**. `pg_jis` contains derived data,
not CPython or ICU codec implementations. The table lineage includes
[CPython 3.12.16](https://github.com/python/cpython/tree/2c2462afc5d978d31f3d073001fc202d269917ff)
as a direct generation input; it also serves as the offline codec reference in `make check-tables`,
and [its license](LICENSES/CPython.txt) is retained for provenance. The
[Microsoft CP932 table in Unicode's vendor archive](https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/WINDOWS/CP932.TXT)
and [Microsoft's BestFit932 table](https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/WindowsBestFit/bestfit932.txt) (SHA-256 `2614cfea35c3c86c41d33198793a84ca44edee3cf0ee0013a61a43fba4ece331`), as well as GNU glibc 2.41, are used for comparison only. No vendor table bytes or glibc
data are copied into the source, reports, or build outputs.

## What is selected, and why

- **JIS X 0208:** rows 1–15 are non-kanji, 16–47 level 1 and 48–94 level 2.
  Unassigned cells never count. In the fixed source's 8,836-cell graphic
  grid, 6,879 are assigned. The one Unicode choice compared to the source
  is 1-32 (GL `2140`): U+005C becomes **U+FF3C**, the fullwidth form.
- **JIS X 0213:2004:** plane 1 has 8,797 assigned positions out of 8,836,
  including 25 two-scalar mappings. Plane 2 has 2,436 assigned out of
  2,444 cells in rows 1, 3, 4, 5, 8, 12–15 and 78–94; the other 6,392
  cells of its 94×94 grid are outside this plane's repertoire. The two
  source differences are 1-1-32 (GL `2140`) U+005C → **U+FF3C**, and
  1-2-18 (GL `2232`) U+007E → **U+FF5E**. These are the documented
  fullwidth EUC choices in
  [CPython's 2004 decoder](https://github.com/python/cpython/blob/2c2462afc5d978d31f3d073001fc202d269917ff/Modules/cjkcodecs/_codecs_jp.c#L290-L305),
  independent of the JIS X 0208 choice. ASCII is available only via the
  separate `allow_ascii` option; JIS X 0201/0212 are not part of the
  repertoire. [Three glibc differences](docs/profiles.md#jisのunicode対応とglibcとの差)
  select the fixed 2004 source's values, not votes among converters.
- **CP932:**
  - Single-byte input accepts `01–7F` and `A1–DF` (190 values). `00` is mapped in the source but rejected by raw APIs because PostgreSQL `text` cannot contain NUL. `80`, `A0`, and `FD–FF` are intentionally out of profile even when the source defines standalone mappings.
  - Two-byte codewords use lead bytes `81–9F` / `E0–FC` and trail bytes `40–7E` / `80–FC`. The 11,280 structural pairs contain 9,604 assigned codewords (1,676 unassigned), including all 1,880 EUDC entries (`U+E000–U+E757`).
  - Strict decode uses ICU UCM `|0` and `|3` entries; `|1` best-fit and `|2` substitution entries do not add assignments.
  - On encode, each of the 9,206 two-byte scalars uses the **numerically lowest strictly decodable value**. This differs from the UCM `|0` representative for exactly 373 scalars: in every case, the lower NEC-selected IBM duplicate in `ED–EE` and the ICU-preferred IBM extension in `FA–FC` decode to the same Unicode scalar (e.g., U+2170: `EEEF` vs `FA40`). Both byte sequences are valid; only the former is canonical in `pg_jis`.
  - Microsoft's published BestFit932 WCTABLE, after excluding best-fit/non-roundtrip codes, agrees with ICU `|0` on all 9,206 two-byte representatives (e.g., `FA40`). `pg_jis` specifies the lower code. This comparison uses fixed tables, not a live Windows API.

## Reproduce and audit

Use CPython 3.12.16 for the release cross-check. Keep source files outside
the repository and retrieve the exact three source files above using the linked
source locations (raw download, not an HTML page). In the repository:

```sh
make check-tables
make check-source-tables MAPPING_SOURCE_DIR=/path/to/source-files
python3 tools/audit_mapping_sources.py /path/to/source-files --json-report mapping-differences.json
# Optional: add --microsoft-bestfit /path/to/bestfit932.txt for the comparator-only WCTABLE check.
```

Each generator verifies the SHA-256 of the input(s) it consumes before
parsing. Omit `--check` on `tools/generate.py` and `tools/generate_cp932.py`
with `--source-dir` to regenerate. The four generated files must match their
checked-in bytes: `jis_tables.h`, `cp932_decoded.h`, `cp932_scalars.h`, and
`cp932_encoded.h`.

The audit checks all JIS slots and assignments, all CP932 singles, every
structural pair, and every canonical code against the reference, and lists
**each** explicit JIS choice and ICU representative difference in the JSON.
Independent SQL tests cover malformed and unassigned byte sequences without
relying on platform codepage conversion. An ICU encoder, iconv, or Windows API
must not overwrite the source selections when its defaults differ.

## Redistribution and notices

For source, PGXN, or Windows redistribution (including embedded tables),
include the root `LICENSE`, this file, and `LICENSES/`. The PostgreSQL
License on project code is not a relicensing of external data. Verify the
notices in each finished archive before signing or publication (run
`python3 tools/check_mapping_notices.py /path/to/extracted/archive` from the
source checkout). Any unexplained mapping change, modified check input, missing
notice, or unresolved separate source condition blocks release.
