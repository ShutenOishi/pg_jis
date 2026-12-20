\set ON_ERROR_STOP on
CREATE EXTENSION IF NOT EXISTS pg_jis;
BEGIN;
SET LOCAL jit = off;
SET LOCAL max_parallel_workers_per_gather = 0;
CREATE FUNCTION pg_temp.baseline_replace(text[], regclass, name, name, boolean)
RETURNS text[] AS :'baseline_library', 'pg_jis_replace_batch_from_table'
LANGUAGE C STABLE STRICT;

CREATE TEMP TABLE prefix_bench_map (src text NOT NULL, dst text NOT NULL);
INSERT INTO prefix_bench_map
SELECT chr(19968+i), '東京' FROM generate_series(0,1535) AS t(i)
UNION ALL
SELECT chr(19968+2*i) || U&'\+0E0100', '異体字' FROM generate_series(0,511) AS t(i)
UNION ALL
SELECT '記号-' || lpad(i::text, 3, '0') || '後', '変換済'
FROM generate_series(0,511) AS t(i)
UNION ALL
VALUES ('記', '置換'), ('ID-001','伝票');
CREATE TEMP TABLE prefix_bench_input AS
SELECT kind, array_agg(src ORDER BY n) AS inputs
FROM (
  SELECT 'japanese_matches' AS kind, i AS n,
         repeat(chr(19968+i%1536)||'市'||chr(19968+(i*29)%1536),36) AS src
  FROM generate_series(1,6000) AS t(i)
  UNION ALL
  SELECT 'japanese_unmatched', i,
         repeat('山川木田畑英藤渡溝橋野', 12)||i::text
  FROM generate_series(1,6000) AS t(i)
  UNION ALL
  SELECT 'mixed_prefix', i,
         repeat('記号-'||lpad((i%640)::text,3,'0')||'後・'||
                chr(19968+2*(i%640))||U&'\+0E0100',16)
  FROM generate_series(1,6000) AS t(i)
  UNION ALL
  SELECT 'ascii_identifiers', i,
         repeat('ITEM alpha/ID-001, record='||lpad(i::text,6,'0')||';',12)
  FROM generate_series(1,6000) AS t(i)
) AS q
GROUP BY kind;

CREATE TEMP TABLE prefix_timing (corpus text, method text, ms double precision);
DO $$
DECLARE
  b record;
  run integer;
  step integer;
  use_new boolean;
  started timestamptz;
  size integer;
BEGIN
  FOR b IN SELECT * FROM prefix_bench_input ORDER BY kind LOOP
    IF pg_temp.baseline_replace(b.inputs,'prefix_bench_map','src','dst',false) IS DISTINCT FROM
       jis_ext.replace_batch_from_table(b.inputs,'prefix_bench_map','src','dst',false)
    THEN RAISE EXCEPTION 'reference and tested outputs differ for %', b.kind; END IF;
    FOR run IN 0..8 LOOP
      FOR step IN 0..1 LOOP
        use_new := (run + step) % 2 = 0;
        started := clock_timestamp();
        IF use_new THEN
          size := cardinality(jis_ext.replace_batch_from_table(b.inputs,'prefix_bench_map','src','dst',false));
        ELSE
          size := cardinality(pg_temp.baseline_replace(b.inputs,'prefix_bench_map','src','dst',false));
        END IF;
        IF run <> 0 THEN
          INSERT INTO prefix_timing VALUES (b.kind, CASE WHEN use_new THEN 'new' ELSE 'base' END,
                                           1000 * extract(epoch FROM clock_timestamp() - started));
        END IF;
        IF size <> 6000 THEN RAISE EXCEPTION 'unexpected output size'; END IF;
      END LOOP;
    END LOOP;
  END LOOP;
END $$;

SELECT corpus, round((percentile_cont(0.5) WITHIN GROUP (ORDER BY ms) FILTER (WHERE method='base'))::numeric, 2) AS baseline_ms,
       round((percentile_cont(0.5) WITHIN GROUP (ORDER BY ms) FILTER (WHERE method='new'))::numeric, 2) AS candidate_ms
FROM prefix_timing GROUP BY corpus ORDER BY corpus;
ROLLBACK;
