DO $$
DECLARE r record;
BEGIN
  SELECT * INTO r FROM jis_ext.audit_summary('[2:5]={今日,NULL,日😀😀,欧😀}'::text[], '0208', 1);
  IF ROW(r.ok,r.total_rows,r.null_rows,r.invalid_rows,r.invalid_units,r.example_indexes) IS DISTINCT FROM ROW(false,4::bigint,1::bigint,2::bigint,3::bigint,ARRAY[4]) THEN RAISE EXCEPTION 'limited summary: %',r; END IF;
  SELECT * INTO r FROM jis_ext.audit_summary('[2:5]={今日,NULL,日😀😀,欧😀}'::text[], '0208', 0);
  IF ROW(r.ok,r.total_rows,r.null_rows,r.invalid_rows,r.invalid_units,r.example_indexes) IS DISTINCT FROM ROW(false,4::bigint,1::bigint,2::bigint,3::bigint,ARRAY[]::int[]) THEN RAISE EXCEPTION 'no examples: %',r; END IF;
  SELECT * INTO r FROM jis_ext.audit_summary('[2:5]={今日,NULL,日😀😀,欧😀}'::text[], '0208');
  IF r.example_indexes IS DISTINCT FROM ARRAY[4,5] THEN RAISE EXCEPTION 'order: %',r; END IF;
  SELECT * INTO r FROM jis_ext.audit_summary(ARRAY[]::text[], '0213');
  IF ROW(r.ok,r.total_rows,r.null_rows,r.invalid_rows,r.invalid_units,r.example_indexes) IS DISTINCT FROM ROW(true,0::bigint,0::bigint,0::bigint,0::bigint,ARRAY[]::int[]) THEN RAISE EXCEPTION 'empty summary: %',r; END IF;
  IF jis_ext.audit_summary(NULL,'0208') IS NOT NULL THEN RAISE EXCEPTION 'summary NULL contract'; END IF;
  BEGIN PERFORM jis_ext.audit_summary(ARRAY['日'],'0208',-1); RAISE EXCEPTION 'negative cap accepted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN PERFORM jis_ext.audit_summary(ARRAY[ARRAY['日']],'0208'); RAISE EXCEPTION 'multidimensional accepted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
END $$;
