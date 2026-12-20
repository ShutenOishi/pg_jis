DO $$
DECLARE r record;
BEGIN
  SELECT * INTO r FROM jis_ext.diagnose_cp932('abcdefghA', 5);
  IF ROW(r.status,r.bytes_before,r.scalar_position,r.utf8_byte_position) IS DISTINCT FROM ROW('byte_limit'::text,5::bigint,6,6) THEN RAISE EXCEPTION 'ASCII budget: %',r; END IF;
  SELECT * INTO r FROM jis_ext.diagnose_cp932('日A本', 4);
  IF ROW(r.status,r.bytes_before,r.scalar_position,r.utf8_byte_position) IS DISTINCT FROM ROW('byte_limit'::text,3::bigint,3,5) THEN RAISE EXCEPTION 'multi-byte budget: %',r; END IF;
  SELECT * INTO r FROM jis_ext.diagnose_cp932('日😀A', 2);
  IF ROW(r.status,r.bytes_before,r.scalar_position,r.utf8_byte_position) IS DISTINCT FROM ROW('unrepresentable'::text,2::bigint,2,4) THEN RAISE EXCEPTION 'unrepresentable: %',r; END IF;
  SELECT * INTO r FROM jis_ext.diagnose_cp932('ｶﾞ日', 4);
  IF ROW(r.status,r.bytes_before,r.scalar_position,r.utf8_byte_position) IS DISTINCT FROM ROW('ok'::text,4::bigint,NULL::int,NULL::int) THEN RAISE EXCEPTION 'fitting text: %',r; END IF;
  IF jis_ext.diagnose_cp932(NULL, 1) IS NOT NULL OR jis_ext.diagnose_cp932('valid', NULL) IS NOT NULL THEN RAISE EXCEPTION 'budget null contract'; END IF;
  BEGIN PERFORM jis_ext.diagnose_cp932('', -1); RAISE EXCEPTION 'negative budget accepted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
END $$;
