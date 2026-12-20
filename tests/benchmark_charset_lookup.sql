\set ON_ERROR_STOP on
CREATE EXTENSION IF NOT EXISTS pg_jis;
BEGIN;
SET LOCAL jit=off;
SET LOCAL max_parallel_workers_per_gather=0;
CREATE FUNCTION pg_temp.baseline_charset(text[], regclass, name)
RETURNS TABLE(input_index integer, ok boolean, invalid_count integer,
              first_invalid_scalar_position integer, first_invalid_utf8_byte_position integer)
AS :'baseline_library', 'pg_jis_diagnose_charset_batch'
LANGUAGE C STABLE STRICT;
CREATE TEMP TABLE charset_bench_rules (token text);
INSERT INTO charset_bench_rules
SELECT chr(19968+i) FROM generate_series(0,1499) s(i)
UNION ALL
SELECT '字'||chr(19968+i)||'列' FROM generate_series(0,499) s(i)
UNION ALL VALUES ('日'), ('語'), ('A'), ('ID'), ('ｶﾞ'), (U&'葛\+0E0100');
CREATE TEMP TABLE charset_bench_inputs AS
SELECT corpus, array_agg(value ORDER BY n) AS inputs
FROM (
    SELECT 'japanese' AS corpus, n,
           repeat('日字'||chr(19968 + n%500)||'列'||chr(19968+n%1500)||'語',24)||'😀' AS value
    FROM generate_series(1,8000) s(n)
    UNION ALL
    SELECT 'ascii_mixed', n, repeat('ID-'||n::text||'Aｶﾞ',24)||'😀'
    FROM generate_series(1,8000) s(n)
) q GROUP BY corpus;
CREATE TEMP TABLE charset_lookup_times(corpus text, label text, ms double precision);
DO $$
DECLARE
  b record;
  i integer;
  j integer;
  started timestamptz;
  new_version boolean;
  result bigint;
BEGIN
  FOR b IN SELECT * FROM charset_bench_inputs LOOP
    IF EXISTS (
        SELECT FROM pg_temp.baseline_charset(b.inputs,'charset_bench_rules','token') p
        FULL JOIN jis_ext.diagnose_charset_batch(b.inputs,'charset_bench_rules','token') q USING (input_index)
        WHERE p IS DISTINCT FROM q
    ) THEN RAISE EXCEPTION 'diagnostics differ for %', b.corpus; END IF;
    FOR i IN 0..8 LOOP
      FOR j IN 0..1 LOOP
        new_version := (i+j)%2=0;
        started := clock_timestamp();
        IF new_version THEN
          SELECT sum(invalid_count::bigint) INTO result
          FROM jis_ext.diagnose_charset_batch(b.inputs,'charset_bench_rules','token');
        ELSE
          SELECT sum(invalid_count::bigint) INTO result
          FROM pg_temp.baseline_charset(b.inputs,'charset_bench_rules','token');
        END IF;
        IF i<>0 THEN
          INSERT INTO charset_lookup_times VALUES (b.corpus,CASE WHEN new_version THEN 'new' ELSE 'base' END,
                                               1000*extract(epoch FROM clock_timestamp()-started));
        END IF;
        IF result <= 0 THEN RAISE EXCEPTION 'expected some nonmembers'; END IF;
      END LOOP;
    END LOOP;
  END LOOP;
END $$;
SELECT corpus, round((percentile_cont(0.5) WITHIN GROUP(ORDER BY ms) FILTER(WHERE label='base'))::numeric,2) AS baseline_ms,
               round((percentile_cont(0.5) WITHIN GROUP(ORDER BY ms) FILTER(WHERE label='new'))::numeric,2) AS candidate_ms
FROM charset_lookup_times GROUP BY corpus ORDER BY corpus;
ROLLBACK;
