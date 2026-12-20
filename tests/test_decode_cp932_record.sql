DO $$
DECLARE
  r text[];
  d text;
  combined bytea := jis_ext.encode_cp932_fixed('A12', 5) || jis_ext.encode_cp932_fixed('日本', 8);
BEGIN
  IF jis_ext.decode_cp932_record(combined, ARRAY[5,8]) IS DISTINCT FROM ARRAY['A12  ','日本    ']
     OR jis_ext.decode_cp932_record(''::bytea, ARRAY[]::integer[]) IS DISTINCT FROM ARRAY[]::text[]
     OR jis_ext.decode_cp932_record(combined,NULL) IS NOT NULL
     OR jis_ext.decode_cp932_record(NULL,ARRAY[0]) IS NOT NULL
  THEN RAISE EXCEPTION 'wrong fixed-width record decode'; END IF;

  r := jis_ext.decode_cp932_record('\x4193fa'::bytea, '[0:2]={1,0,2}'::integer[]);
  IF r IS DISTINCT FROM '[0:2]={A,"",日}'::text[] THEN
    RAISE EXCEPTION 'custom field indexes or empty fields changed: %',r;
  END IF;
  BEGIN PERFORM jis_ext.decode_cp932_record('\x4193fa'::bytea, ARRAY[2,1]);
    RAISE EXCEPTION 'a two-byte code crossed a field boundary';
  EXCEPTION WHEN character_not_in_repertoire THEN
    GET STACKED DIAGNOSTICS d = PG_EXCEPTION_DETAIL;
    IF d <> 'Field 1, record byte 2.' THEN RAISE EXCEPTION 'wrong CP932 field or byte: %',d; END IF;
  END;
  BEGIN PERFORM jis_ext.decode_cp932_record(combined,ARRAY[5,7]);
    RAISE EXCEPTION 'short field widths accepted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN PERFORM jis_ext.decode_cp932_record(combined,ARRAY[5,9]);
    RAISE EXCEPTION 'long field widths accepted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN PERFORM jis_ext.decode_cp932_record(''::bytea,ARRAY[[0,0],[0,0]]);
    RAISE EXCEPTION 'multidimensional widths accepted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN PERFORM jis_ext.decode_cp932_record(''::bytea,ARRAY[0,NULL]);
    RAISE EXCEPTION 'NULL width accepted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN PERFORM jis_ext.decode_cp932_record(''::bytea,ARRAY[-1]);
    RAISE EXCEPTION 'negative width accepted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN PERFORM jis_ext.decode_cp932_record(''::bytea,array_fill(0,ARRAY[10001]));
    RAISE EXCEPTION 'excess field count accepted';
  EXCEPTION WHEN program_limit_exceeded THEN NULL; END;
END $$;

DO $$
DECLARE d text;
BEGIN
  IF jis_ext.decode_cp932(jis_ext.encode_cp932(repeat('A12345678ｶﾞ日本',2049)))
       IS DISTINCT FROM repeat('A12345678ｶﾞ日本',2049)
  THEN RAISE EXCEPTION 'large CP932 roundtrip changed'; END IF;
  BEGIN PERFORM jis_ext.decode_cp932('\x4142434445464700494a'::bytea);
    RAISE EXCEPTION 'NUL in an ASCII block accepted';
  EXCEPTION WHEN character_not_in_repertoire THEN
    GET STACKED DIAGNOSTICS d = PG_EXCEPTION_DETAIL;
    IF d <> 'First invalid codeword starts at byte 8.'
    THEN RAISE EXCEPTION 'wrong first CP932 byte: %',d; END IF;
  END;
  BEGIN PERFORM jis_ext.encode_cp932(repeat('A',16)||'😀');
    RAISE EXCEPTION 'unsupported scalar after skipped ASCII accepted';
  EXCEPTION WHEN untranslatable_character THEN
    GET STACKED DIAGNOSTICS d = PG_EXCEPTION_DETAIL;
    IF d <> 'First unsupported Unicode scalar is at position 17.'
    THEN RAISE EXCEPTION 'wrong first scalar after ASCII run: %',d; END IF;
  END;
  BEGIN PERFORM jis_ext.encode_cp932_fixed(repeat('A',20),15);
    RAISE EXCEPTION 'fixed-width ASCII overflow accepted';
  EXCEPTION WHEN string_data_right_truncation THEN
    GET STACKED DIAGNOSTICS d = PG_EXCEPTION_DETAIL;
    IF d <> 'First scalar exceeding the field width is at position 16 (UTF-8 byte 16).'
    THEN RAISE EXCEPTION 'wrong fixed-width overflow after ASCII run: %',d; END IF;
  END;
END $$;
