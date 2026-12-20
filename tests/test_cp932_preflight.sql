DO $$
DECLARE details text; r record;
BEGIN
  IF (SELECT array_agg(field_index ORDER BY field_index) FROM jis_ext.diagnose_cp932_fields(
          '[-1:2]={日,NULL,日A,😀}'::text[],'[-1:2]={2,1,2,4}')) IS DISTINCT FROM ARRAY[-1,0,1,2]
     OR (SELECT array_agg(status ORDER BY field_index) FROM jis_ext.diagnose_cp932_fields(
          '[-1:2]={日,NULL,日A,😀}'::text[],'[-1:2]={2,1,2,4}'))
          IS DISTINCT FROM ARRAY['ok','null_field','byte_limit','unrepresentable']
     OR EXISTS(SELECT FROM jis_ext.diagnose_cp932_fields('{}','{}'))
     OR EXISTS(SELECT FROM jis_ext.diagnose_cp932_fields(NULL,ARRAY[0]))
     THEN RAISE EXCEPTION 'unexpected field check'; END IF;
  SELECT * INTO r FROM jis_ext.diagnose_cp932_fields(ARRAY['日A'],ARRAY[2]);
  IF ROW(r.bytes_before,r.first_invalid_scalar_position,r.first_invalid_utf8_byte_position)
      IS DISTINCT FROM ROW(2,2,4) THEN RAISE EXCEPTION '%',r; END IF;
  BEGIN
    PERFORM * FROM jis_ext.diagnose_cp932_fields(ARRAY[''],'[0:0]={1}');
    RAISE EXCEPTION 'different field bounds accepted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  IF (SELECT array_agg(status ORDER BY byte_position) FROM jis_ext.scan_cp932('\x41fa4a93fa0042'))
     IS DISTINCT FROM ARRAY['noncanonical','invalid_codeword'] OR
     (SELECT array_agg(byte_position ORDER BY byte_position) FROM jis_ext.scan_cp932('\x41fa4a93fa0042',false))
       IS DISTINCT FROM ARRAY[1,2,4,6] OR
     (SELECT canonical_code FROM jis_ext.scan_cp932('\xfa4a')) IS DISTINCT FROM 34644 OR
     (SELECT unicode_scalar FROM jis_ext.scan_cp932('\xfa4a')) IS DISTINCT FROM 8544 OR
     (SELECT raw FROM jis_ext.scan_cp932('\x8197fe',false) ORDER BY byte_position DESC LIMIT 1)
       IS DISTINCT FROM '\xfe'::bytea
     OR EXISTS (SELECT FROM jis_ext.scan_cp932('\x0041',false,0))
  THEN RAISE EXCEPTION 'unexpected CP932 scan result'; END IF;
  IF jis_ext.canonicalize_cp932('\x41fa4a93fa') IS DISTINCT FROM '\x41875493fa'::bytea OR
    jis_ext.canonicalize_cp932('') IS DISTINCT FROM ''::bytea OR
    jis_ext.canonicalize_cp932(NULL) IS NOT NULL THEN RAISE EXCEPTION 'unexpected canonical output'; END IF;
  BEGIN PERFORM jis_ext.canonicalize_cp932(decode(repeat('41',33)||'0081','hex'));
    RAISE EXCEPTION 'NUL accepted';
  EXCEPTION WHEN character_not_in_repertoire THEN
    GET STACKED DIAGNOSTICS details=PG_EXCEPTION_DETAIL;
    IF details <> 'First invalid codeword starts at byte 34.' THEN RAISE EXCEPTION '%',details; END IF;
  END;
END $$;
