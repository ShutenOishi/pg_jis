\set ON_ERROR_STOP on
CREATE EXTENSION IF NOT EXISTS pg_jis;
BEGIN;
SET LOCAL jit = off;
SET LOCAL max_parallel_workers_per_gather = 0;

CREATE TEMP TABLE fixed_input AS
SELECT 'short_mixed' AS corpus, '日'||lpad(i::text, 8, '0')||'Aｶﾞ' AS txt, 24 AS field_bytes
FROM generate_series(1,12000) AS t(i)
UNION ALL
SELECT 'long_japanese', repeat('東京都高等学校', 12)||i::text, 224
FROM generate_series(1,12000) AS t(i);
ANALYZE fixed_input;

DO $$
BEGIN
  IF EXISTS (
    SELECT FROM fixed_input AS i
    CROSS JOIN LATERAL (SELECT jis_ext.encode_cp932(i.txt) AS raw OFFSET 0) AS b
    CROSS JOIN LATERAL (SELECT jis_ext.encode_cp932_fixed(i.txt, i.field_bytes) AS fixed OFFSET 0) AS f
    WHERE f.fixed IS DISTINCT FROM
          jis_ext.encode_cp932(i.txt || repeat(' ', i.field_bytes - jis_ext.octet_length_cp932(i.txt)::int))
       OR f.fixed IS DISTINCT FROM b.raw || decode(repeat('20', i.field_bytes - octet_length(b.raw)), 'hex')
  ) THEN RAISE EXCEPTION 'benchmark encoding methods differ'; END IF;
END;
$$;

CREATE TEMP TABLE fixed_timings (corpus text, method text, ms double precision);
DO $$
DECLARE
  c text;
  methods text[] := ARRAY['fixed', 'measure_then_encode', 'encode_then_append'];
  m text;
  round integer;
  step integer;
  started timestamptz;
  n bigint;
BEGIN
  FOREACH c IN ARRAY ARRAY['short_mixed', 'long_japanese'] LOOP
    -- Round 0 warms every method; rotate the order of 9 measured runs.
    FOR round IN 0..9 LOOP
      FOR step IN 0..2 LOOP
        m := methods[1 + (round + step) % 3];
        started := clock_timestamp();
        IF m = 'fixed' THEN
          SELECT sum(octet_length(jis_ext.encode_cp932_fixed(txt, field_bytes)))
          INTO n FROM fixed_input WHERE corpus = c;
        ELSIF m = 'measure_then_encode' THEN
          SELECT sum(octet_length(jis_ext.encode_cp932(
                       txt || repeat(' ', field_bytes - jis_ext.octet_length_cp932(txt)::int))))
          INTO n FROM fixed_input WHERE corpus = c;
        ELSE
          SELECT sum(octet_length(b.raw || decode(repeat('20', field_bytes - octet_length(b.raw)), 'hex')))
          INTO n FROM fixed_input AS i
          CROSS JOIN LATERAL (SELECT jis_ext.encode_cp932(i.txt) AS raw OFFSET 0) AS b
          WHERE i.corpus = c;
        END IF;
        IF round <> 0 THEN
          INSERT INTO fixed_timings VALUES (c,m,1000 * extract(epoch FROM clock_timestamp() - started));
        END IF;
        IF n IS DISTINCT FROM 12000::bigint * (CASE c WHEN 'short_mixed' THEN 24 ELSE 224 END)
        THEN RAISE EXCEPTION 'unexpected output length: %', n; END IF;
      END LOOP;
    END LOOP;
  END LOOP;
END;
$$;
SELECT corpus, method, count(*) AS runs,
       round(percentile_cont(0.5) WITHIN GROUP (ORDER BY ms)::numeric, 3) AS median_ms
FROM fixed_timings GROUP BY corpus, method ORDER BY corpus, method;
ROLLBACK;
