\set ON_ERROR_STOP on
CREATE EXTENSION IF NOT EXISTS pg_jis;
BEGIN;
SET LOCAL jit = off;
SET LOCAL max_parallel_workers_per_gather = 0;
CREATE TEMP TABLE tokens(token text);
INSERT INTO tokens SELECT '用語'||i FROM generate_series(1,1000) n(i);
CREATE TEMP TABLE sample(arr text[]);
INSERT INTO sample SELECT array_agg('前 用語'||(i%1000+1)||' / 😀' ORDER BY i)
  FROM generate_series(1,600) n(i);
CREATE TEMP TABLE times(batch boolean, ms double precision);
DO $$
DECLARE x text[]; scalar_result text[]; batch_result text[]; i int; j int; b bool; t timestamptz; keep text[];
BEGIN
  SELECT arr INTO x FROM sample;
  SELECT array_agg(jis_ext.keep_chars_in_charset(v,'tokens','token') ORDER BY n)
    INTO scalar_result FROM unnest(x) WITH ORDINALITY a(v,n);
  batch_result := jis_ext.keep_batch_in_charset(x,'tokens','token');
  IF scalar_result IS DISTINCT FROM batch_result THEN RAISE EXCEPTION 'different output'; END IF;
  SELECT array_agg(jis_ext.drop_chars_in_charset(v,'tokens','token') ORDER BY n)
    INTO scalar_result FROM unnest(x) WITH ORDINALITY a(v,n);
  IF scalar_result IS DISTINCT FROM jis_ext.drop_batch_in_charset(x,'tokens','token')
    THEN RAISE EXCEPTION 'different inverse output'; END IF;
  FOR i IN 0..6 LOOP FOR j IN 0..1 LOOP
    b:=(i+j)%2=0; t:=clock_timestamp();
    IF b THEN keep:=jis_ext.keep_batch_in_charset(x,'tokens','token');
    ELSE SELECT array_agg(jis_ext.keep_chars_in_charset(v,'tokens','token') ORDER BY n)
            INTO keep FROM unnest(x) WITH ORDINALITY a(v,n); END IF;
    IF i>0 THEN INSERT INTO times VALUES(b,1000*extract(epoch FROM clock_timestamp()-t)); END IF;
    IF keep IS DISTINCT FROM batch_result THEN RAISE EXCEPTION 'unequal results'; END IF;
  END LOOP; END LOOP;
END $$;
SELECT batch,round(percentile_cont(.5) WITHIN GROUP(ORDER BY ms)::numeric,2) AS median_ms
FROM times GROUP BY batch ORDER BY batch;
ROLLBACK;
