"""Install/restore regressions. Run only against a disposable server and install."""
from contextlib import contextmanager
import os
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory
from uuid import uuid4


if os.environ.get("PG_JIS_TEST_DISPOSABLE") != "1":
    raise SystemExit("Set PG_JIS_TEST_DISPOSABLE=1 only for a disposable PostgreSQL installation.")
ENV = {**os.environ, "PGCLIENTENCODING": "UTF8"}
PG_CONFIG = os.environ.get("PG_CONFIG", "pg_config")
SUFFIX = ".exe" if os.name == "nt" else ""
SCHEMA = "JIS_試験"


def run(command, *args, sql=None):
    p = subprocess.run([str(command), *map(str, args)], text=True, encoding="utf-8",
                       env=ENV, input=sql, capture_output=True, check=False)
    if p.returncode != 0:
        raise SystemExit(f"{Path(command).name} failed ({p.returncode}):\n{p.stdout}{p.stderr}")
    return p.stdout


BINDIR = Path(run(PG_CONFIG, "--bindir").strip())
CONTROL = Path(run(PG_CONFIG, "--sharedir").strip()) / "extension" / "pg_jis.control"


def client(tool, *args, sql=None):
    return run(BINDIR / (tool + SUFFIX), *args, sql=sql)


def psql(db, sql):
    return client("psql", "-X", "-v", "ON_ERROR_STOP=1", "-d", db, sql=sql)


@contextmanager
def disposable_db(encoding):
    name = "pg_jis_ci_" + uuid4().hex[:16]
    client("createdb", "-T", "template0", "-E", encoding, name)
    try:
        yield name
    finally:
        client("dropdb", "--if-exists", name)


@contextmanager
def custom_control():
    original = CONTROL.read_bytes()
    changed, n = re.subn(rb"^schema[ \t]*=[^\r\n]*",
                          f"schema = '{SCHEMA}'".encode("utf-8"), original, flags=re.M)
    if n != 1:
        raise RuntimeError("Expected one schema setting in pg_jis.control.")
    try:
        CONTROL.write_bytes(changed)
        yield
    finally:
        CONTROL.write_bytes(original)


def verify_non_utf8_is_rejected():
    with disposable_db("SQL_ASCII") as db:
        psql(db, """
DO $$
BEGIN
  IF getdatabaseencoding() <> 'SQL_ASCII' THEN
    RAISE EXCEPTION 'expected an isolated SQL_ASCII database';
  END IF;
  BEGIN
    CREATE EXTENSION pg_jis;
    RAISE EXCEPTION 'installed pg_jis in a non-UTF8 database';
  EXCEPTION WHEN feature_not_supported THEN
    IF SQLERRM <> 'pg_jis requires a UTF8 database' THEN RAISE; END IF;
  END;
  IF EXISTS (SELECT FROM pg_extension WHERE extname='pg_jis')
     OR EXISTS (SELECT FROM pg_namespace WHERE nspname='jis_ext')
  THEN RAISE EXCEPTION 'failed install left an extension or schema behind'; END IF;
END $$;
""")
    print("PASS: install rejects a non-UTF8 database without leaving extension objects")


def verify_custom_restore():
    with TemporaryDirectory(prefix="pg-jis-restore-") as tmp, custom_control(), \
         disposable_db("UTF8") as src, disposable_db("UTF8") as dst:
        psql(src, """
BEGIN;
CREATE SCHEMA "JIS_試験";
GRANT CREATE ON SCHEMA "JIS_試験" TO PUBLIC;
DO $$
BEGIN
  BEGIN
    CREATE EXTENSION pg_jis WITH SCHEMA "JIS_試験";
    RAISE EXCEPTION 'custom schema granted to PUBLIC was accepted';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END
$$;
ROLLBACK;
""")
        for db in (src, dst):
            psql(db, """
CREATE SCHEMA "JIS_試験";
CREATE EXTENSION pg_jis WITH SCHEMA "JIS_試験";
DO $$ BEGIN
  IF (SELECT array_agg(version ORDER BY version)
      FROM pg_available_extension_versions WHERE name='pg_jis')
       IS DISTINCT FROM ARRAY['1.0']::text[] THEN RAISE EXCEPTION 'expected only 1.0'; END IF;
END $$;
""")
        psql(src, """
CREATE TABLE "JIS_試験".sample(x text CHECK ("JIS_試験".is_cp932(x)));
INSERT INTO "JIS_試験".sample VALUES ('日ｶﾞ');
CREATE VIEW "JIS_試験".restored_view AS
SELECT "JIS_試験".keep_chars(x, '0208') AS x FROM "JIS_試験".sample;
""")
        dump = Path(tmp) / "archive.dump"
        toc = Path(tmp) / "archive.list"
        client("pg_dump", "-Fc", "-f", dump, src)
        lines = client("pg_restore", "-l", dump).splitlines()
        schema_row = re.compile(r"^\d+;\s+\d+\s+\d+\s+SCHEMA - " + re.escape(SCHEMA) + r"\s")
        positions = [i for i, line in enumerate(lines) if schema_row.match(line)]
        if len(positions) != 1:
            raise RuntimeError(f"expected one archive entry for the preinstalled schema: {lines}")
        i = positions[0]
        lines[i] = ";" + lines[i]
        toc.write_text("\n".join(lines) + "\n", encoding="utf-8")
        client("pg_restore", "--exit-on-error", "-L", toc, "-d", dst, dump)
        psql(dst, """
DO $$
BEGIN
  IF NOT EXISTS (SELECT FROM "JIS_試験".restored_view WHERE x='日')
     OR NOT EXISTS (SELECT FROM pg_catalog.pg_extension e JOIN pg_catalog.pg_namespace n
         ON n.oid=e.extnamespace WHERE e.extname='pg_jis' AND n.nspname='JIS_試験')
  THEN RAISE EXCEPTION 'custom schema restore verification failed'; END IF;
END $$;
""")
    print("PASS: custom schema archive dump/restore with extension preinstalled")


if __name__ == "__main__":
    verify_non_utf8_is_rejected()
    verify_custom_restore()
