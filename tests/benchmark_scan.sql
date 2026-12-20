\set ON_ERROR_STOP on
-- Run in an isolated test database, with baseline_library set to the absolute path of the reference pg_jis shared library.
CREATE EXTENSION IF NOT EXISTS pg_jis;
BEGIN;
SET LOCAL jit = off;
SET LOCAL max_parallel_workers_per_gather = 0;
CREATE FUNCTION pg_temp.baseline_scan(text,text,boolean,boolean,integer)
RETURNS TABLE(scalar_position integer, utf8_byte_position integer, unit text, scalar_count integer,
              repertoire_mask integer, valid boolean)
AS :'baseline_library','pg_jis_scan' LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;
CREATE TEMP TABLE fixtures AS
SELECT i,t.* FROM generate_series(1,12000) s(i)
CROSS JOIN LATERAL (VALUES ('ascii_short','prefix'||i), ('ascii_long',repeat('A',512)||i),
 ('mixed_failure',repeat('A',512)||'日😀'||i), ('failure_first','😀'||repeat('A',512)||i),
 ('japanese',repeat('日本語',64)||'😀'||i), ('ascii_rejected',repeat('A',512)||i)) t(kind,value);
CREATE INDEX ON fixtures(kind);
ANALYZE fixtures;
CREATE TEMP TABLE timings(kind text, arm int, ms double precision);
DO $$
DECLARE kind_ text; pass int; arm_ int; at timestamptz; total bigint; allowed boolean;
BEGIN
 IF EXISTS(SELECT FROM fixtures f WHERE
    ARRAY(SELECT r::text FROM pg_temp.baseline_scan(value,'0213',kind<>'ascii_rejected',true,4) r)
    IS DISTINCT FROM ARRAY(SELECT r::text FROM jis_ext.scan(value,'0213',kind<>'ascii_rejected',true,4) r))
 THEN RAISE EXCEPTION 'rows differ'; END IF;
 FOR kind_ IN SELECT DISTINCT kind FROM fixtures LOOP
  allowed := kind_ <> 'ascii_rejected';
  FOR pass IN 0..8 LOOP
   FOR arm_ IN SELECT a FROM generate_series(0,1) a ORDER BY (a+pass)%2 LOOP
    at := clock_timestamp();
    IF arm_=0 THEN
     SELECT count(*) INTO total FROM fixtures f CROSS JOIN LATERAL pg_temp.baseline_scan(value,'0213',allowed,true,4) WHERE kind=kind_;
    ELSE
     SELECT count(*) INTO total FROM fixtures f CROSS JOIN LATERAL jis_ext.scan(value,'0213',allowed,true,4) WHERE kind=kind_;
    END IF;
    IF pass>0 THEN INSERT INTO timings VALUES(kind_,arm_,extract(epoch FROM clock_timestamp()-at)*1000); END IF;
   END LOOP;
  END LOOP;
 END LOOP;
END $$;
SELECT kind,
 round((percentile_cont(0.5) WITHIN GROUP(ORDER BY ms) FILTER(WHERE arm=0))::numeric,2) AS baseline_ms,
 round((percentile_cont(0.5) WITHIN GROUP(ORDER BY ms) FILTER(WHERE arm=1))::numeric,2) AS candidate_ms
FROM timings GROUP BY kind ORDER BY kind;
ROLLBACK;
