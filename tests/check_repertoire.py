"""Compare actual PostgreSQL masks with independently enumerated decoder sets."""
import os
import random
import tempfile
import subprocess
import sys
from itertools import product
from pathlib import Path

TABLES = [(1, "euc_jp", range(1, 16), b""),
          (2, "euc_jp", range(16, 48), b""),
          (16, "euc_jp", range(48, 95), b""),
          (4, "euc_jis_2004", range(1, 95), b""),
          (8, "euc_jis_2004", (1, 3, 4, 5, 8, 12, 13, 14, 15, *range(78, 95)), b"\x8f")]
mapping = {}

def record(seq, codec, flag):
    try:
        word = seq.decode(codec)
    except UnicodeDecodeError:
        return
    if word != "\0":
        mapping[word] = mapping.get(word, 0) | flag

for flag, codec, rows, prefix in TABLES:
    for row, cell in product(rows, range(1, 95)):
        record(prefix + bytes([row + 160, cell + 160]), codec, flag)

for single in (*range(128), *range(0xa1, 0xe0)):
    record(bytes([single]), "cp932", 32)
for lead, trail in product((*range(0x81, 0xa0), *range(0xe0, 0xfd)), range(0x40, 0xfd)):
    if trail != 0x7f:
        record(bytes([lead, trail]), "cp932", 32)

source_dir = os.environ.get("PG_JIS_MAPPING_SOURCE_DIR")
if source_dir:
    sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
    from generate import repertoire
    scalars, pairs = repertoire(Path(source_dir))
    fixed = {chr(u): mask for u, mask in scalars.items() if u}
    fixed.update({chr(a) + chr(b): 4 for a, b in pairs})
    if mapping != fixed:
        raise SystemExit("fixed input profile differs from the CPython reference")
    mapping = fixed

seeded = random.Random(932)
# Check every BMP scalar (not just assigned values), all positive astral cases,
# plus 10,000 additional supplementary-plane samples.
for cp in (*range(1, 0x10000), *(seeded.randrange(0x10000, 0x110000) for _ in range(10000))):
    if not 0xd800 <= cp <= 0xdfff:
        mapping.setdefault(chr(cp), 0)

commands = ["SET client_encoding TO UTF8;",
            "CREATE TEMP TABLE jis_case(input_hex text, expected integer);",
            "COPY jis_case FROM STDIN;"]
commands.extend(f"{word.encode('utf-8').hex()}\t{mask}" for word, mask in mapping.items())
commands.extend([r"\.", """WITH cases AS (
  SELECT convert_from(decode(input_hex, 'hex'), 'UTF8') AS s, input_hex, expected
    FROM jis_case
)
SELECT input_hex, expected, jis_ext.unit_mask(s)
  FROM cases
 WHERE jis_ext.unit_mask(s) <> expected
    OR jis_ext.is_0208(s) <> ((expected & 19) <> 0)
    OR jis_ext.is_0213(s) <> ((expected & 12) <> 0)
    OR jis_ext.is_cp932(s) <> ((expected & 32) <> 0)
    OR jis_ext.is_valid(s, '0208_nonkanji') <> ((expected & 1) <> 0)
    OR jis_ext.is_valid(s, '0208_level1') <> ((expected & 2) <> 0)
    OR jis_ext.is_valid(s, '0208_level2') <> ((expected & 16) <> 0)
    OR jis_ext.is_valid(s, '0213_plane1') <> ((expected & 4) <> 0)
    OR jis_ext.is_valid(s, '0213_plane2') <> ((expected & 8) <> 0)
    OR jis_ext.matching_profiles(s) IS DISTINCT FROM ARRAY(
      SELECT target FROM (VALUES (1,'0208',19),(2,'0208_nonkanji',1),(3,'0208_level1',2),
                         (4,'0208_level2',16),(5,'0213',12),(6,'0213_plane1',4),
                         (7,'0213_plane2',8),(8,'cp932',32)) p(ord,target,bits)
      WHERE (expected & bits) <> 0 ORDER BY ord
    )
    OR ((jis_ext.inspect_unit(s)).cp932_code IS NOT NULL) <> ((expected & 32) <> 0)
 LIMIT 20;""", ""])
if os.environ.get("PG_JIS_CHECK_ALL_SCALARS") == "1":
    # The positive repertoire is already in jis_case, including all pairs.
    # Enumerate all additional valid scalar values in PostgreSQL without
    # sending a million unassigned rows over the client connection.
    commands.insert(-1, """SELECT cp, jis_ext.unit_mask(chr(cp))
FROM generate_series(1,1114111) g(cp)
WHERE CASE WHEN cp BETWEEN 55296 AND 57343 THEN false ELSE
    CASE WHEN EXISTS (SELECT FROM jis_case
      WHERE input_hex = encode(convert_to(chr(cp), 'UTF8'), 'hex')) THEN false
    ELSE jis_ext.unit_mask(chr(cp)) <> 0 END END
LIMIT 20;""")
    commands.insert(-2, "CREATE INDEX ON jis_case(input_hex);")
    if os.environ.get("PG_JIS_SINGLE_DATA"):
        raise SystemExit("full scalar check needs a normal disposable test server")
single = os.environ.get("PG_JIS_SINGLE_DATA")
if single:
    work = os.path.abspath(os.environ["PG_JIS_SINGLE_WORK"])
    dir_fd, data_path = tempfile.mkstemp(prefix="jis-cases-", dir=work, text=True)
    with os.fdopen(dir_fd, "w", encoding="ascii") as out:
        out.write("\n".join(commands[3:-3]) + "\n")
    commands = commands[:2] + [
        "COPY jis_case FROM '" + data_path.replace("'", "''") + "';",
        commands[-2],
    ]
    result = subprocess.run(
        ["postgres", "--single", "-j", "-D", single, "-c", "client_encoding=UTF8", "postgres"],
        input="\n\n".join(commands) + "\n\n", capture_output=True,
        text=True, encoding="utf-8", check=True)
    os.unlink(data_path)
    if any(marker in result.stdout + result.stderr for marker in ("ERROR:", "FATAL:", "PANIC:", "input_hex = ")):
        print(result.stdout + result.stderr, file=sys.stderr)
        raise SystemExit("Single-user SQL and CPython repertoire results differ")
else:
    result = subprocess.run(
        ["psql", "-X", "-qAt", "-v", "ON_ERROR_STOP=1"],
        input="\n".join(commands), capture_output=True,
        text=True, encoding="utf-8", check=True)
if not single and result.stdout.strip():
    print(result.stdout, file=sys.stderr)
    raise SystemExit("SQL and CPython repertoire results differ")
print(f"PASS: {len(mapping)} single-scalar or two-scalar cases, eleven API checks per case")
if os.environ.get("PG_JIS_CHECK_ALL_SCALARS") == "1":
    print("PASS: all 1,112,063 PostgreSQL-representable Unicode scalars checked, preserving positive fixtures")
