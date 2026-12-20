\set ON_ERROR_STOP on
BEGIN;
SET LOCAL jit = off;
SET LOCAL max_parallel_workers_per_gather = 0;
CREATE TEMP TABLE samples AS
SELECT kind, ARRAY[CASE WHEN kind='early' THEN '😀' ELSE 'A' || i END,
                   repeat('東京都',8), repeat('ｶﾅ',6),
                   CASE WHEN kind='late' THEN '😀' ELSE '取込' END] AS v,
       ARRAY[12,48,12,4] AS w
FROM unnest(ARRAY['valid','early','late']) AS s(kind),
     generate_series(1,10000) AS n(i);
CREATE TEMP TABLE times(kind text, candidate boolean, ms double precision);
DO $$
DECLARE c text; i int; j int; use_candidate bool; started timestamptz; result bigint;
BEGIN
  IF EXISTS (SELECT FROM samples
    WHERE jis_ext.fits_cp932_record(v,w) IS DISTINCT FROM
          NOT EXISTS(SELECT FROM jis_ext.diagnose_cp932_fields(v,w) WHERE status <> 'ok'))
  THEN RAISE EXCEPTION 'fixed-width fit and diagnosis disagree'; END IF;

  FOREACH c IN ARRAY ARRAY['valid','early','late'] LOOP
    FOR i IN 0..8 LOOP
      FOR j IN 0..1 LOOP
        use_candidate := (i+j)%2=0;
        started := clock_timestamp();
        IF use_candidate THEN
          SELECT count(*) INTO result FROM samples WHERE kind=c AND jis_ext.fits_cp932_record(v,w);
        ELSE
          SELECT count(*) INTO result FROM samples WHERE kind=c AND NOT EXISTS (
            SELECT FROM jis_ext.diagnose_cp932_fields(v,w) WHERE status <> 'ok');
        END IF;
        IF i>0 THEN
          INSERT INTO times VALUES(c,use_candidate,1000*extract(epoch FROM clock_timestamp()-started));
        END IF;
        IF result <> (CASE WHEN c='valid' THEN 10000 ELSE 0 END)
        THEN RAISE EXCEPTION 'unexpected count for %: %', c, result; END IF;
      END LOOP;
    END LOOP;
  END LOOP;
END $$;
SELECT kind,
       round((percentile_cont(.5) WITHIN GROUP(ORDER BY ms) FILTER (WHERE NOT candidate))::numeric,2) AS diagnostics_ms,
       round((percentile_cont(.5) WITHIN GROUP(ORDER BY ms) FILTER (WHERE candidate))::numeric,2) AS predicate_ms
FROM times GROUP BY kind ORDER BY kind;
ROLLBACK;
