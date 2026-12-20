-- Run in a disposable test database as a superuser with a trusted reference build
-- built against exactly the same PostgreSQL installation, already on the server.
-- psql -X -v baseline_library=/absolute/path/to/baseline.so -f tests/benchmark_encode.sql
\set ON_ERROR_STOP on
BEGIN;
SET LOCAL jit=off;
SET LOCAL max_parallel_workers_per_gather=0;
CREATE FUNCTION pg_temp.reference_encode(text) RETURNS bytea
AS :'baseline_library','pg_jis_cp932_encode' LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;
CREATE TEMP TABLE fixtures AS
SELECT i,t.* FROM generate_series(1,12000) s(i)
CROSS JOIN LATERAL (VALUES
   ('short', '日本'||i),
   ('japanese', repeat('山川田中東京日本語会議資料髙橋株式会社',7)||i),
   ('mixed', repeat('A9ｶﾞ開発①髙橋',15)||i),
   ('ascii',repeat('A',128)||i),
   ('kana',repeat('ｶﾞ',64)||i)) t(kind,value);
CREATE INDEX ON fixtures(kind);
ANALYZE fixtures;
CREATE TEMP TABLE timings(kind text, arm int, ms double precision);
DO $$
DECLARE k text; pass int; a int; start_ timestamptz; total bigint;
BEGIN
 IF EXISTS(SELECT FROM fixtures WHERE pg_temp.reference_encode(value)
                                IS DISTINCT FROM jis_ext.encode_cp932(value))
 THEN RAISE EXCEPTION 'encoded bytes differ'; END IF;
 FOR k IN SELECT DISTINCT kind FROM fixtures ORDER BY kind LOOP
   FOR pass IN 0..8 LOOP
     FOR a IN SELECT arm FROM (VALUES(0),(1)) AS v(arm) ORDER BY (arm+pass)%2 LOOP
       start_:=clock_timestamp();
       IF a=0 THEN
         SELECT sum(octet_length(pg_temp.reference_encode(value))) INTO total FROM fixtures WHERE kind=k;
       ELSE
         SELECT sum(octet_length(jis_ext.encode_cp932(value))) INTO total FROM fixtures WHERE kind=k;
       END IF;
       IF pass>0 THEN INSERT INTO timings VALUES(k,a,extract(epoch FROM clock_timestamp()-start_)*1000); END IF;
     END LOOP;
   END LOOP;
 END LOOP;
END $$;
SELECT kind,round((percentile_cont(.5) WITHIN GROUP(ORDER BY ms) FILTER(WHERE arm=0))::numeric,2) baseline_ms,
            round((percentile_cont(.5) WITHIN GROUP(ORDER BY ms) FILTER(WHERE arm=1))::numeric,2) candidate_ms
FROM timings GROUP BY kind ORDER BY kind;
ROLLBACK;
