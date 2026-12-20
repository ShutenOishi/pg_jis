BEGIN;
SET LOCAL search_path=pg_catalog;
-- Installed, parsed SQL bodies bind the same-schema is_valid function.
DO $$
DECLARE matched integer;
BEGIN
  SELECT count(DISTINCT p.oid) INTO matched
  FROM pg_proc p
  JOIN pg_depend d ON d.classid='pg_proc'::regclass AND d.objid=p.oid
       AND d.refclassid='pg_proc'::regclass AND d.deptype='n'
  WHERE p.oid IN ('jis_ext.is_0208(text,boolean)'::regprocedure,
                  'jis_ext.is_0213(text,boolean)'::regprocedure,
                  'jis_ext.is_cp932(text)'::regprocedure)
    AND p.prosqlbody IS NOT NULL
    AND d.refobjid='jis_ext.is_valid(text,text,boolean)'::regprocedure;
  IF matched IS DISTINCT FROM 3 THEN RAISE EXCEPTION 'expected parsed binding, got %',matched; END IF;
END$$;
CREATE ROLE jis_review_wrappers;
GRANT USAGE ON SCHEMA jis_ext TO jis_review_wrappers;
REVOKE EXECUTE ON FUNCTION jis_ext.is_valid(text,text,boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION jis_ext.is_0208(text,boolean), jis_ext.is_0213(text,boolean), jis_ext.is_cp932(text) TO jis_review_wrappers;
SET LOCAL ROLE jis_review_wrappers;
DO $$
BEGIN
    BEGIN PERFORM jis_ext.is_0208('日'); RAISE EXCEPTION 'expected EXECUTE on is_valid'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN PERFORM jis_ext.is_0213('日'); RAISE EXCEPTION 'expected EXECUTE on is_valid'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN PERFORM jis_ext.is_cp932('日'); RAISE EXCEPTION 'expected EXECUTE on is_valid'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END$$;
RESET ROLE;
GRANT EXECUTE ON FUNCTION jis_ext.is_valid(text,text,boolean) TO jis_review_wrappers;
SET LOCAL ROLE jis_review_wrappers;
DO $$
BEGIN
    IF jis_ext.is_0208('日') IS DISTINCT FROM true
       OR jis_ext.is_0213(U&'か\309A') IS DISTINCT FROM true
       OR jis_ext.is_cp932(U&'\E000') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'granted role failed wrapper'; END IF;
END$$;
RESET ROLE;

DO $$
DECLARE
    many text; duplicate text := chr(983040); extension text := chr(1048576);
    repl text := repeat('A',4096); r record;
BEGIN
    SELECT string_agg(chr(i),'' ORDER BY i) INTO many FROM generate_series(983040,1048575) g(i);
    SELECT * INTO STRICT r FROM jis_ext.rank_invalid_units(many||duplicate,'0208',1);
    IF ROW(r.unit,r.occurrences,r.first_scalar_position,r.first_utf8_byte_position)
          IS DISTINCT FROM ROW(duplicate,2,1,1) THEN RAISE EXCEPTION '65,536 known distinct units and later repeated unit'; END IF;
    BEGIN PERFORM * FROM jis_ext.rank_invalid_units(many||extension,'0208',1);
          RAISE EXCEPTION 'expected 65,537 distinct result limit'; EXCEPTION WHEN SQLSTATE '54000' THEN NULL; END;
    IF EXISTS(SELECT FROM jis_ext.rank_invalid_units(many||extension,'0208',0))
       THEN RAISE EXCEPTION 'zero rows should not aggregate'; END IF;
    IF octet_length(jis_ext.replace_invalid(repeat('😀',8192),'0208',repl,true)) IS DISTINCT FROM 33554432
        OR octet_length(jis_ext.replace_invalid(repeat('A',33554433),'0208','',true)) IS DISTINCT FROM 33554433
       THEN RAISE EXCEPTION 'replacement result limit edge/unchanged'; END IF;
    BEGIN PERFORM jis_ext.replace_invalid(repeat('😀',8193),'0208',repl,true);
          RAISE EXCEPTION 'expected 32 MiB limit'; EXCEPTION WHEN SQLSTATE '54000' THEN NULL; END;
    BEGIN PERFORM jis_ext.replace_invalid('', '0208', repl||'A', true);
          RAISE EXCEPTION 'expected 4096-byte replacement limit'; EXCEPTION WHEN SQLSTATE '54000' THEN NULL; END;
    IF (SELECT input_index FROM jis_ext.audit(array_fill('日'::text,ARRAY[1],ARRAY['-2147483648'::integer]),'0208')) IS DISTINCT FROM '-2147483648'::integer
        OR (SELECT input_index FROM jis_ext.audit(array_fill('日'::text,ARRAY[1],ARRAY[2147483646]),'0208')) IS DISTINCT FROM 2147483646 THEN
          RAISE EXCEPTION 'audit array index bounds'; END IF;
    IF jis_ext.fits_cp932('日','9223372036854775807'::bigint) IS DISTINCT FROM true THEN RAISE EXCEPTION 'bigint width fit'; END IF;
    BEGIN PERFORM jis_ext.fits_cp932('', '-9223372036854775808'::bigint);
          RAISE EXCEPTION 'expected negative budget error'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
    BEGIN PERFORM jis_ext.encode_cp932_fixed('', '9223372036854775807'::bigint);
          RAISE EXCEPTION 'expected bigint high width error'; EXCEPTION WHEN SQLSTATE '54000' THEN NULL; END;
    BEGIN PERFORM jis_ext.encode_cp932_fixed('', '-9223372036854775808'::bigint);
          RAISE EXCEPTION 'expected bigint low width error'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
END$$;
ROLLBACK;

BEGIN;
CREATE TEMP TABLE jis_review_toasted(t text, b bytea);
ALTER TABLE jis_review_toasted ALTER t SET STORAGE EXTERNAL, ALTER b SET STORAGE EXTERNAL;
INSERT INTO jis_review_toasted
VALUES (repeat('日Aｶﾞ',10000),decode(repeat('93fa41b6de',10000),'hex'));
DO $$
DECLARE r record;
BEGIN
    IF NOT EXISTS (SELECT FROM pg_catalog.pg_class
        WHERE oid='jis_review_toasted'::regclass AND pg_catalog.pg_relation_size(reltoastrelid)>0)
    THEN RAISE EXCEPTION 'expected an external TOAST relation'; END IF;
    SELECT * INTO STRICT r FROM jis_review_toasted;
    IF jis_ext.decode_cp932(r.b) IS DISTINCT FROM r.t
        OR jis_ext.encode_cp932(r.t) IS DISTINCT FROM r.b
        OR jis_ext.encode_cp932_fixed(r.t,50001) IS DISTINCT FROM r.b||'\x20'::bytea
        OR jis_ext.octet_length_cp932(r.t) IS DISTINCT FROM 50000::bigint
        OR jis_ext.fits_cp932(r.t,49999) IS DISTINCT FROM false
        OR jis_ext.is_valid(r.t,'cp932') IS DISTINCT FROM true
        OR jis_ext.first_invalid(r.t||'😀','cp932') IS DISTINCT FROM 40001
        OR (jis_ext.diagnose(r.t||'😀','cp932')).first_invalid_utf8_byte_position IS DISTINCT FROM 100001
        OR jis_ext.invalid_count(r.t||'😀','cp932') IS DISTINCT FROM 1
        OR (SELECT s.utf8_byte_position FROM jis_ext.scan(r.t||'😀','cp932') s) IS DISTINCT FROM 100001
    THEN RAISE EXCEPTION 'external TOAST values differ from inline behavior'; END IF;
END$$;
ROLLBACK;

DO $$
BEGIN
   IF jis_ext.clip_cp932(U&'\E000\E757',3) IS DISTINCT FROM U&'\E000'
       OR jis_ext.clip_cp932(U&'\2170',1) IS DISTINCT FROM ''
       OR jis_ext.clip_cp932(U&'\2170',2) IS DISTINCT FROM U&'\2170' THEN
       RAISE EXCEPTION 'EUDC boundaries or CP932 alias width changed'; END IF;
END$$;
