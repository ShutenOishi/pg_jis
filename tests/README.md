# Tests

Run tests in a disposable UTF8 database:

```sh
make check-tables
make
make install
createdb -E UTF8 -T template0 pg_jis_test
PGDATABASE=pg_jis_test make test-sql
PGDATABASE=pg_jis_test python3 tests/check_repertoire.py
PGDATABASE=pg_jis_test psql -X -f tests/benchmark.sql
```

The repertoire check compares the actual SQL extension to the documented
CPython profiles, rather than claiming all Unicode/JIS mapping conventions
are identical. It includes all non-NUL BMP scalars, all mapped supplementary
scalars, 10,000 sampled supplementary inputs (deduplicated), and all 25
two-scalar JIS sequences, and checks masks, all three whole-string tests and the five JIS subsets, as well as whether the CP932 encoder has a canonical code for each unit.

When local socket connections are disallowed, use a disposable, **stopped**
server cluster and a previously installed extension. Set
`PG_JIS_SINGLE_DATA=/absolute/cluster/path` and
`PG_JIS_SINGLE_WORK=/absolute/writable/directory` to run the same repertoire
check using the PostgreSQL single-user backend. `postgres` for the cluster's
major version must be on PATH; only the cluster owner should run it.
