BEGIN;
CREATE TEMP TABLE audit_1936_tokens (token text);
INSERT INTO audit_1936_tokens VALUES ('a'),('ab'),('bc'),('葛'),(U&'葛\+0E0100'),(NULL),('');
DO $$
DECLARE
  r record;
  layout integer[] := '[-2:1]={0,1,2,2}';
  v bytea := decode('4193fafa4a','hex');
  repr text := U&'\2160';
  bad bytea := decode('419300','hex');
  d text;
BEGIN
  IF jis_ext.decode_cp932_record(v,layout) IS DISTINCT FROM '[-2:1]={"",A,日,Ⅰ}'::text[]
     OR jis_ext.encode_cp932_record('[-2:1]={"",A,日,Ⅰ}'::text[],layout) IS DISTINCT FROM decode('4193fa8754','hex')
     OR NOT jis_ext.is_valid_cp932_record(v,layout)
     OR jis_ext.is_valid_cp932_record(v,ARRAY[1,1,1,2])
     OR jis_ext.is_canonical_cp932(v)
     OR NOT jis_ext.is_canonical_cp932(jis_ext.canonicalize_cp932(v))
     OR jis_ext.first_invalid_cp932(v) <> 0
     OR jis_ext.first_invalid_cp932(bad) <> 2 THEN RAISE EXCEPTION 'record alias/field semantics'; END IF;
  BEGIN
    PERFORM jis_ext.decode_cp932_record(bad,ARRAY[1,2]);
    RAISE EXCEPTION 'expected invalid CP932';
  EXCEPTION WHEN SQLSTATE '22021' THEN
    GET STACKED DIAGNOSTICS d=PG_EXCEPTION_DETAIL;
    IF d <> 'Field 2, record byte 2.' THEN RAISE EXCEPTION 'unexpected decode detail %',d; END IF;
  END;
  BEGIN
    PERFORM jis_ext.canonicalize_cp932(bad);
    RAISE EXCEPTION 'expected invalid CP932';
  EXCEPTION WHEN SQLSTATE '22021' THEN
    GET STACKED DIAGNOSTICS d=PG_EXCEPTION_DETAIL;
    IF d <> 'First invalid codeword starts at byte 2.' THEN RAISE EXCEPTION 'unexpected canonicalize detail %',d; END IF;
  END;
  FOR r IN SELECT * FROM jis_ext.diagnose_cp932_record(bad,ARRAY[1,3]) LOOP
    IF ROW(r.status,r.field_index,r.field_byte_position,r.record_byte_position)
      IS DISTINCT FROM ROW('short_record'::text,2,3,4) THEN RAISE EXCEPTION 'length precedence %',r; END IF;
  END LOOP;
  IF (SELECT array_agg(status ORDER BY field_index) FROM jis_ext.diagnose_cp932_fields('[-2:1]={"",日,😀,NULL}'::text[],'[-2:1]={0,2,5,1}'))
       IS DISTINCT FROM ARRAY['ok','ok','unrepresentable','null_field']
     OR jis_ext.fits_cp932_record('[-2:1]={"",日,😀,NULL}'::text[],'[-2:1]={0,2,5,1}') THEN RAISE EXCEPTION 'write preflight'; END IF;
  SELECT * INTO STRICT r FROM jis_ext.scan_cp932(bad);
  IF ROW(r.byte_position,r.byte_width,r.raw,r.unicode_scalar,r.canonical_code,r.status)
    IS DISTINCT FROM ROW(2,1,decode('93','hex'),NULL::integer,NULL::integer,'invalid_codeword'::text) THEN RAISE EXCEPTION 'raw error detail %',r; END IF;
  SELECT * INTO r FROM jis_ext.inspect_unit(repr);
  IF r.cp932_code IS DISTINCT FROM x'8754'::integer THEN RAISE EXCEPTION 'canonical code'; END IF;
  SELECT * INTO r FROM jis_ext.inspect_unit(U&'か\309A');
  IF ROW(r.unicode_scalars,r.repertoire_mask,r.jis0208_level,r.jis0213_plane,r.cp932_code)
    IS DISTINCT FROM ROW(ARRAY[12363,12442],4,-1,1,NULL::integer) THEN RAISE EXCEPTION 'pair info %',r; END IF;
  SELECT * INTO STRICT r FROM jis_ext.preview_replace_from_json(U&'😀か\309A','0213',jsonb_build_object('😀か','日'));
  IF ROW(r.original,r.scalar_count,r.status) IS DISTINCT FROM ROW('😀'::text,1,'unmapped'::text)
    THEN RAISE EXCEPTION 'preview swallowed valid pair %',r; END IF;
  SELECT * INTO STRICT r FROM jis_ext.preview_replace_from_json('日😀','0213',jsonb_build_object('日😀','本'));
  IF ROW(r.original,r.scalar_count,r.status) IS DISTINCT FROM ROW('日😀'::text,2,'mapped'::text)
    THEN RAISE EXCEPTION 'preview explicit pair %',r; END IF;
  SELECT * INTO r FROM jis_ext.diagnose_cp932('日😀',2);
  IF ROW(r.status,r.bytes_before,r.scalar_position,r.utf8_byte_position) IS DISTINCT FROM ROW('unrepresentable'::text,2::bigint,2,4)
    THEN RAISE EXCEPTION 'write diagnostic priority %',r; END IF;
  SELECT * INTO r FROM jis_ext.audit_summary(ARRAY[NULL::text,NULL], '0208', 0);
  IF ROW(r.ok,r.total_rows,r.null_rows,r.invalid_rows,r.invalid_units,r.example_indexes) IS DISTINCT FROM ROW(true,2::bigint,2::bigint,0::bigint,0::bigint,ARRAY[]::integer[])
    THEN RAISE EXCEPTION 'null-only audit summary %',r; END IF;
  IF jis_ext.keep_chars(U&'Aか\309A😀','0213') IS DISTINCT FROM U&'か\309A'
     OR jis_ext.drop_chars(U&'Aか\309A😀','0213') IS DISTINCT FROM 'A😀'
     OR jis_ext.keep_chars(U&'Aか\309A😀','0213_plane2') IS DISTINCT FROM ''
     OR NOT jis_ext.is_in_charset(U&'ab葛\+0E0100','audit_1936_tokens','token')
     OR jis_ext.is_in_charset('abc','audit_1936_tokens','token')
     OR jis_ext.keep_chars_in_charset(U&'abc葛\+0E0100😀','audit_1936_tokens','token') IS DISTINCT FROM U&'ab葛\+0E0100'
    THEN RAISE EXCEPTION 'profile and token filtering'; END IF;
END $$;
ROLLBACK;
