DO $$
DECLARE d text; r record; i int; val bytea;
BEGIN
  val := jis_ext.encode_cp932_record('[-1:2]={A,"",日,ｱ}'::text[], '[-1:2]={2,0,3,1}'::int[]);
  IF val IS DISTINCT FROM '\x412093fa20b1'::bytea OR
     jis_ext.decode_cp932_record(val,'[-1:2]={2,0,3,1}') IS DISTINCT FROM '[-1:2]={"A ","","日 ",ｱ}'::text[] OR
     jis_ext.encode_cp932_record('{}','{}') <> ''::bytea OR
     jis_ext.encode_cp932_record(NULL,'{}') IS NOT NULL OR
     jis_ext.encode_cp932_record(ARRAY[repeat('ｱ',10000)],ARRAY[10000]) IS DISTINCT FROM jis_ext.encode_cp932(repeat('ｱ',10000))
  THEN RAISE EXCEPTION 'record encoding differs from layout'; END IF;
  BEGIN PERFORM jis_ext.encode_cp932_record(ARRAY['A'],'[0:0]={1}'); RAISE EXCEPTION 'bounds accepted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN PERFORM jis_ext.encode_cp932_record(ARRAY[NULL::text],ARRAY[0]); RAISE EXCEPTION 'NULL accepted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN PERFORM jis_ext.encode_cp932_record(ARRAY['日A','😀'],ARRAY[4,1]); RAISE EXCEPTION 'unmappable accepted';
  EXCEPTION WHEN untranslatable_character THEN GET STACKED DIAGNOSTICS d=PG_EXCEPTION_DETAIL;
    IF d <> 'Field 2, scalar 1 (UTF-8 byte 1).' THEN RAISE EXCEPTION '%',d; END IF; END;
  BEGIN PERFORM jis_ext.encode_cp932_record(ARRAY['日A'],ARRAY[2]); RAISE EXCEPTION 'overflow accepted';
  EXCEPTION WHEN string_data_right_truncation THEN GET STACKED DIAGNOSTICS d=PG_EXCEPTION_DETAIL;
    IF d <> 'Field 1, scalar 2 (UTF-8 byte 4).' THEN RAISE EXCEPTION '%',d; END IF; END;
  SELECT * INTO r FROM jis_ext.diagnose_cp932_record(val,'[-1:2]={2,0,3,1}');
  IF ROW(r.status,r.field_index,r.field_byte_position,r.record_byte_position)
    IS DISTINCT FROM ROW('ok'::text,NULL::int,NULL::int,NULL::int) THEN RAISE EXCEPTION '%',r; END IF;
  SELECT * INTO r FROM jis_ext.diagnose_cp932_record(val,'[-1:3]={2,0,1,2,1}');
  IF ROW(r.status,r.field_index,r.field_byte_position,r.record_byte_position)
    IS DISTINCT FROM ROW('invalid_codeword'::text,1,1,3) THEN RAISE EXCEPTION '%',r; END IF;
  SELECT * INTO r FROM jis_ext.diagnose_cp932_record('\x00'::bytea,'[-1:1]={0,1,2}');
  IF ROW(r.status,r.field_index,r.field_byte_position,r.record_byte_position)
    IS DISTINCT FROM ROW('short_record'::text,1,1,2) THEN RAISE EXCEPTION '%',r; END IF;
  SELECT * INTO r FROM jis_ext.diagnose_cp932_record(val,ARRAY[4]);
  IF ROW(r.status,r.field_index,r.field_byte_position,r.record_byte_position)
    IS DISTINCT FROM ROW('long_record'::text,NULL::int,NULL::int,5) THEN RAISE EXCEPTION '%',r; END IF;
  FOR i IN 0..32 LOOP
    val := convert_to(repeat('A',i),'UTF8') || '\x00'::bytea || convert_to(repeat('B',33),'UTF8');
    IF jis_ext.first_invalid_cp932(val) IS DISTINCT FROM i+1 OR jis_ext.is_canonical_cp932(val)
    THEN RAISE EXCEPTION 'invalid NUL at %',i+1; END IF;
  END LOOP;
  IF jis_ext.is_canonical_cp932(''::bytea) IS DISTINCT FROM true OR
    jis_ext.is_canonical_cp932('\x418754b693fa'::bytea) IS DISTINCT FROM true OR
    jis_ext.is_canonical_cp932('\xfa4a'::bytea) IS DISTINCT FROM false OR
    jis_ext.is_canonical_cp932(NULL) IS NOT NULL THEN RAISE EXCEPTION 'canonical byte predicate'; END IF;
END $$;
