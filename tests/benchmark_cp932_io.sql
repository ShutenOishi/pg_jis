\set ON_ERROR_STOP on
CREATE EXTENSION IF NOT EXISTS pg_jis;
BEGIN;
SET LOCAL jit=off;
SET LOCAL max_parallel_workers_per_gather=0;

CREATE FUNCTION pg_temp.baseline_decode(bytea)
RETURNS text AS :'baseline_library', 'pg_jis_cp932_decode'
LANGUAGE C IMMUTABLE STRICT;
CREATE FUNCTION pg_temp.baseline_fixed(text,bigint)
RETURNS bytea AS :'baseline_library', 'pg_jis_encode_cp932_fixed'
LANGUAGE C IMMUTABLE STRICT;

CREATE TEMP TABLE codec_io AS
SELECT kind, txt, jis_ext.encode_cp932(txt) AS raw, octet_length(jis_ext.encode_cp932(txt)) + 12 AS width
FROM (
    SELECT 'ascii' AS kind, repeat('Order ID=AX7; status=OK/01. ',12)||i::text AS txt
      FROM generate_series(1,12000) n(i)
    UNION ALL
    SELECT 'mixed', repeat('12345-ABCDEFG 日本語 ｶﾞ ABC ',8)||i::text
      FROM generate_series(1,12000) n(i)
    UNION ALL
    SELECT 'japanese', repeat('東京都高校学校番号',12)||i::text
      FROM generate_series(1,12000) n(i)
    UNION ALL
    SELECT 'kana', repeat('ｶﾀｶﾅｶﾞﾊﾟ',16)||i::text
      FROM generate_series(1,12000) n(i)
) c;
CREATE INDEX ON codec_io(kind);
ANALYZE codec_io;
DO $$
BEGIN
 IF EXISTS (SELECT FROM codec_io
     WHERE convert_to(pg_temp.baseline_decode(raw),'UTF8') IS DISTINCT FROM convert_to(jis_ext.decode_cp932(raw),'UTF8')
        OR pg_temp.baseline_fixed(txt,width) IS DISTINCT FROM jis_ext.encode_cp932_fixed(txt,width))
 THEN RAISE EXCEPTION 'baseline and candidate codec outputs differ'; END IF;
END $$;
CREATE TEMP TABLE codec_times(corpus text, call text, candidate boolean, ms double precision);
DO $$
DECLARE
  c text;
  task text;
  i integer;
  j integer;
  t timestamptz;
  new_version boolean;
  n bigint;
BEGIN
  FOREACH c IN ARRAY ARRAY['ascii','mixed','japanese','kana'] LOOP
    FOREACH task IN ARRAY ARRAY['decode','fixed'] LOOP
      FOR i IN 0..8 LOOP
        FOR j IN 0..1 LOOP
          new_version := (i+j)%2=0;
          t:=clock_timestamp();
          IF task='decode' AND new_version THEN
            SELECT sum(octet_length(jis_ext.decode_cp932(raw))) INTO n FROM codec_io WHERE kind=c;
          ELSIF task='decode' THEN
            SELECT sum(octet_length(pg_temp.baseline_decode(raw))) INTO n FROM codec_io WHERE kind=c;
          ELSIF new_version THEN
            SELECT sum(octet_length(jis_ext.encode_cp932_fixed(txt,width))) INTO n FROM codec_io WHERE kind=c;
          ELSE
            SELECT sum(octet_length(pg_temp.baseline_fixed(txt,width))) INTO n FROM codec_io WHERE kind=c;
          END IF;
          IF i<>0 THEN
            INSERT INTO codec_times VALUES(c,task,new_version,1000*extract(epoch FROM clock_timestamp()-t));
          END IF;
          IF n<=0 THEN RAISE EXCEPTION 'no results for timing'; END IF;
        END LOOP;
      END LOOP;
    END LOOP;
  END LOOP;
END $$;
SELECT call, corpus,
       round((percentile_cont(0.5) WITHIN GROUP(ORDER BY ms) FILTER(WHERE NOT candidate))::numeric,2) AS baseline_ms,
       round((percentile_cont(0.5) WITHIN GROUP(ORDER BY ms) FILTER(WHERE candidate))::numeric,2) AS candidate_ms
FROM codec_times GROUP BY call,corpus ORDER BY call,corpus;
ROLLBACK;
