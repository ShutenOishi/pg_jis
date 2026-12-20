"""Verify every structurally eligible CP932 codeword through PostgreSQL."""
import os
import random
import subprocess
import tempfile

LEADS = (*range(0x81, 0xa0), *range(0xe0, 0xfd))
TRAILS = (*range(0x40, 0x7f), *range(0x80, 0xfd))
wordlist = [(bytes([x]), x in range(1, 128) or 0xa1 <= x <= 0xdf)
            for x in range(256)]
wordlist += [(bytes((a, b)), True) for a in LEADS for b in TRAILS]

rows = []
for data, permitted in wordlist:
    try:
        s = data.decode("cp932") if permitted else None
    except UnicodeDecodeError:
        s = None
    row = [data.hex(), r"\N", r"\N"]
    if s is not None:
        row[1] = s.encode("utf-8").hex()
        row[2] = s.encode("cp932").hex()
    rows.append("\t".join(row))

create = "CREATE TEMP TABLE codec(raw_hex text, unicode_hex text, canonical_hex text);"
check = """DO $$
BEGIN
    IF EXISTS (
      SELECT FROM codec
      WHERE jis_ext.is_canonical_cp932(decode(raw_hex,'hex')) IS DISTINCT FROM coalesce(raw_hex = canonical_hex, false) OR CASE
        WHEN unicode_hex IS NULL THEN jis_ext.first_invalid_cp932(decode(raw_hex,'hex')) <> 1
        ELSE (
          jis_ext.first_invalid_cp932(decode(raw_hex,'hex')) <> 0 OR
          encode(jis_ext.canonicalize_cp932(decode(raw_hex,'hex')), 'hex') IS DISTINCT FROM canonical_hex OR
          encode(convert_to(jis_ext.decode_cp932(decode(raw_hex,'hex')), 'UTF8'), 'hex') <> unicode_hex OR
          encode(jis_ext.encode_cp932(convert_from(decode(unicode_hex, 'hex'), 'UTF8')), 'hex') <> canonical_hex OR
          jis_ext.octet_length_cp932(convert_from(decode(unicode_hex, 'hex'), 'UTF8')) <> length(canonical_hex)/2
        )
      END
    ) THEN RAISE EXCEPTION 'CP932 codeword mismatch'; END IF;
END $$;"""
# Test full streams as well as isolated words. Keep deterministic cases and
# the byte offset of the first invalid unit, without guessing resynchronization.
rng = random.Random(932)
words = [bytes.fromhex(r.split("\t")[0]) for r in rows if "\\N" not in r]
streams = []
for i in range(1024):
    # Move multibyte units across the fast path's 8-byte boundaries.
    raw = b"A" * (i % 37) + b"".join(rng.choice(words) for _ in range(i % 41))
    decoded = raw.decode("cp932")
    streams.append((raw.hex(), decoded.encode("utf-8").hex(),
                    decoded.encode("cp932").hex(), 0))
    # Place NUL or a dangling lead after valid codewords.
    broken = raw + (b"\x81" if i % 2 else b"\0" + b"A" * 12)
    streams.append((broken.hex(), r"\N", r"\N", len(raw) + 1))
stream_rows = ["\t".join(map(str, entry)) for entry in streams]
stream_table = "CREATE TEMP TABLE streams(raw_hex text, unicode_hex text, canonical_hex text, bad int);"
stream_check = """DO $$
DECLARE r record;
BEGIN
  SELECT s.raw_hex,s.bad INTO r FROM streams s CROSS JOIN LATERAL (SELECT decode(s.raw_hex,'hex') AS raw) x
  WHERE jis_ext.first_invalid_cp932(raw) IS DISTINCT FROM bad
     OR jis_ext.is_canonical_cp932(raw) IS DISTINCT FROM (COALESCE(raw_hex=canonical_hex,false))
     OR CASE WHEN bad=0 THEN
          encode(convert_to(jis_ext.decode_cp932(raw),'UTF8'),'hex') IS DISTINCT FROM unicode_hex
          OR encode(jis_ext.canonicalize_cp932(raw),'hex') IS DISTINCT FROM canonical_hex
        ELSE NOT EXISTS(SELECT FROM jis_ext.scan_cp932(raw,true,10000) y
                        WHERE y.status='invalid_codeword' AND y.byte_position=bad)
        END
  LIMIT 1;
  IF FOUND THEN RAISE EXCEPTION 'CP932 stream mismatch at byte % in %',r.bad,r.raw_hex; END IF;
END $$;"""
single = os.environ.get("PG_JIS_SINGLE_DATA")
if single:
    wd = os.path.abspath(os.environ["PG_JIS_SINGLE_WORK"])
    with tempfile.TemporaryDirectory(dir=wd) as tempdir:
        def copy_file(table, items):
            path = os.path.join(tempdir, table + ".tsv")
            with open(path, "w", encoding="ascii", newline="\n") as dest:
                dest.write("\n".join(items) + "\n")
            return f"COPY {table} FROM '" + path.replace("'", "''") + "';"

        result = subprocess.run(
            ["postgres", "--single", "-j", "-D", single, "-c", "client_encoding=UTF8", "postgres"],
            input="\n\n".join([create, copy_file("codec", rows), check,
                               stream_table, copy_file("streams", stream_rows), stream_check, ""]),
            text=True, encoding="utf-8", capture_output=True, check=True)
    if any(marker in result.stdout + result.stderr for marker in ("ERROR:", "FATAL:", "PANIC:")):
        raise SystemExit(result.stdout + result.stderr)
else:
    copy = "COPY codec FROM STDIN;"
    subprocess.run(["psql", "-X", "-qAt", "-v", "ON_ERROR_STOP=1"],
                   input="\n".join([create, copy, *rows, r"\.", check, stream_table, "COPY streams FROM STDIN;",
                                    *stream_rows, r"\.", stream_check, ""]),
                   text=True, encoding="utf-8", check=True)
print(f"PASS: {len(rows)} CP932 raw codewords and exact canonical encoding")
print(f"PASS: {len(stream_rows)} CP932 streams with mixed widths, aliases or invalid tails")
