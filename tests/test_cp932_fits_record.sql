DO $$
DECLARE
  v text[];
  w integer[] := '[-2:1]={1,0,4,3}';
BEGIN
  IF jis_ext.fits_cp932_record('{}','{}') IS DISTINCT FROM true OR
     jis_ext.fits_cp932_record(NULL,'{}') IS NOT NULL OR
     jis_ext.fits_cp932_record('{}',NULL) IS NOT NULL OR
     jis_ext.fits_cp932_record(ARRAY['ｱ'::text],ARRAY[1]) IS DISTINCT FROM true OR
     jis_ext.fits_cp932_record(ARRAY['日本'],ARRAY[3]) IS DISTINCT FROM false OR
     jis_ext.fits_cp932_record(ARRAY['😀'],ARRAY[4]) IS DISTINCT FROM false OR
     jis_ext.fits_cp932_record(ARRAY[NULL::text],ARRAY[2]) IS DISTINCT FROM false OR
     jis_ext.fits_cp932_record(ARRAY[repeat('ｱ',10000)],ARRAY[10000]) IS DISTINCT FROM true
  THEN RAISE EXCEPTION 'unexpected CP932 record fit'; END IF;

  FOREACH v SLICE 1 IN ARRAY ARRAY[
    ARRAY['a','','日本','あA'], ARRAY['a','x','日本','あA'],
    ARRAY['A','','日本語','あA'], ARRAY['a','','日',NULL],
    ARRAY['a','','日本','😀'], ARRAY['é','','日本','あA']
  ] LOOP
    -- An explicit bound reconstructs the same shape for the two public APIs.
    v := ('[-2:1]=' || v::text)::text[];
    IF jis_ext.fits_cp932_record(v, w) IS DISTINCT FROM
        (NOT EXISTS(SELECT FROM jis_ext.diagnose_cp932_fields(v,w) WHERE status <> 'ok'))
    THEN RAISE EXCEPTION 'diagnosis disagreement: %', v; END IF;
  END LOOP;
  BEGIN PERFORM jis_ext.fits_cp932_record(ARRAY['a'], '[0:0]={1}'); RAISE EXCEPTION 'bounds accepted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN PERFORM jis_ext.fits_cp932_record(ARRAY['😀','日'], ARRAY[5,-1]); RAISE EXCEPTION 'negative width accepted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN PERFORM jis_ext.fits_cp932_record(ARRAY['a'], ARRAY[NULL::int]); RAISE EXCEPTION 'NULL width accepted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN PERFORM jis_ext.fits_cp932_record(ARRAY[['a']], ARRAY[[1]]); RAISE EXCEPTION 'multidimensional array accepted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
END $$;
