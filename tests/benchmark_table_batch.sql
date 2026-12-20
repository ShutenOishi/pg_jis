\set ON_ERROR_STOP on
CREATE EXTENSION IF NOT EXISTS pg_jis;
BEGIN;
SET LOCAL jit = off;
SET LOCAL max_parallel_workers_per_gather = 0;
CREATE TEMP TABLE batch_perf_map (src text, dst text);
INSERT INTO batch_perf_map
SELECT '字'||i::text||'字', '仮'||i::text||'仮'
FROM generate_series(1,500) s(i)
UNION ALL
SELECT '仮'||i::text||'仮', '先'||i::text||'先'
FROM generate_series(1,500) s(i);
CREATE TEMP TABLE batch_perf_input AS
SELECT n, '前字'||(1+n%500)::text||'字後' AS src FROM generate_series(1,1500) n;
CREATE FUNCTION pg_temp.map_scalar() RETURNS text[] LANGUAGE SQL AS $$
SELECT array_agg(jis_ext.replace_from_table(src,'batch_perf_map','src','dst',true) ORDER BY n)
FROM batch_perf_input
$$;
CREATE FUNCTION pg_temp.map_batch() RETURNS text[] LANGUAGE SQL AS $$
SELECT jis_ext.replace_batch_from_table(array_agg(src ORDER BY n),'batch_perf_map','src','dst',true)
FROM batch_perf_input
$$;
DO $$
BEGIN
  IF pg_temp.map_scalar() IS DISTINCT FROM pg_temp.map_batch() THEN
    RAISE EXCEPTION 'benchmark results differ';
  END IF;
END
$$;
\timing on
SELECT 'scalar' AS method, cardinality(pg_temp.map_scalar());
SELECT 'batch' AS method, cardinality(pg_temp.map_batch());
SELECT 'batch' AS method, cardinality(pg_temp.map_batch());
SELECT 'scalar' AS method, cardinality(pg_temp.map_scalar());
SELECT 'scalar' AS method, cardinality(pg_temp.map_scalar());
SELECT 'batch' AS method, cardinality(pg_temp.map_batch());
\timing off
ROLLBACK;
