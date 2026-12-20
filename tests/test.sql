CREATE EXTENSION IF NOT EXISTS pg_jis;
SET search_path = jis_ext, pg_catalog;
DO $$
BEGIN
    IF NOT is_0208('日本語') OR is_0208('A')
        OR NOT is_0208('A日本語', true)
        OR NOT is_0213('𠮟') OR is_0208('𠮟')
        OR NOT is_cp932('Aｶﾞ①髙')
        OR is_0208('ｶﾞ') OR NOT is_0208('ガ')
        OR is_0208('ｶ') OR NOT is_cp932('ｶ')
        OR NOT is_0208('〜') OR is_cp932('〜')
        OR is_0208('～') OR NOT is_cp932('～')
        OR NOT is_cp932(chr(57344)) OR is_0208(chr(57344))
        OR is_cp932(chr(128)) OR is_cp932('😀')
        OR NOT is_0213(U&'か\309A') OR is_0208(U&'か\309A')
        OR is_0208(U&'か\3099') OR NOT is_0208('が')
        OR is_0213('葛' || chr(917760))
        OR first_invalid(U&'か\309A😀カ', '0213') <> 3
        OR first_invalid('日本', '0208') <> 0
        OR invalid_count('A😀日C', '0208') <> 3
        OR invalid_count('A😀日C', '0208', true) <> 1
        OR NOT is_0208('') OR is_0208(NULL) IS NOT NULL
        OR first_invalid(repeat('A', 8192) || '😀', '0208', true) <> 8193
        OR first_invalid('1234567😀', 'cp932') <> 8
        OR NOT is_0213('1234567' || U&'か\309A', true)
        OR unit_mask('亜') & 2 = 0 OR unit_mask('弌') & 16 = 0
        OR unit_mask(U&'か\309A') <> 4 THEN
        RAISE EXCEPTION 'scalar/sequence/NULL repertoire tests failed';
    END IF;
    IF (SELECT count(*) FROM scan('A😀日C', '0208')) <> 3
        OR (SELECT count(*) FROM scan('ABC', '0208', false, true, 2)) <> 2
        OR (SELECT count(*) FROM scan('ABC', '0208', false, true, 0)) <> 0
        OR NOT EXISTS (
            SELECT FROM scan(U&'か\309A😀カ', '0213') s
            WHERE scalar_position = 3 AND utf8_byte_position = 7 AND unit = '😀'
                  AND scalar_count = 1 AND repertoire_mask = 0 AND NOT valid
        ) OR NOT is_0208(repeat('日本語', 10000))
        OR first_invalid(repeat('日本語', 10000) || '😀', '0208') <> 30001 THEN
        RAISE EXCEPTION 'scan, limit or toasted text tests failed';
    END IF;
    BEGIN
        PERFORM is_valid('日', 'unknown');
        RAISE EXCEPTION 'unknown profile accepted';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
    BEGIN
        PERFORM unit_mask('日本');
        RAISE EXCEPTION 'multiple independent scalar values accepted as one unit';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
    BEGIN
        PERFORM * FROM scan('日', '0208', false, false, -1);
        RAISE EXCEPTION 'negative diagnostic limit accepted';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
END
$$;
-- A fresh installation is pinned to its own schema, never public.
DO $$
BEGIN
    IF NOT EXISTS (SELECT FROM pg_catalog.pg_extension e
        JOIN pg_catalog.pg_namespace n ON n.oid=e.extnamespace
        WHERE extname='pg_jis' AND n.nspname='jis_ext' AND NOT extrelocatable)
       OR pg_catalog.to_regprocedure('public.is_valid(text,text,boolean)') IS NOT NULL
    THEN RAISE EXCEPTION 'fresh installation schema isolation failed'; END IF;
END
$$;

DO $$
BEGIN
    IF jis_ext.octet_length_cp932('Aｶﾞ日本') <> 7
       OR jis_ext.octet_length_cp932('') <> 0
       OR jis_ext.octet_length_cp932(chr(57344)) <> 2
       OR NOT jis_ext.fits_cp932('Aｶﾞ日本', 7)
       OR jis_ext.fits_cp932('Aｶﾞ日本', 6)
       OR jis_ext.fits_cp932('😀', 100)
       OR jis_ext.fits_cp932(repeat('a', 8192), 8191)
       OR NOT jis_ext.fits_cp932('', 0)
       OR jis_ext.fits_cp932(NULL, 1) IS NOT NULL
    THEN RAISE EXCEPTION 'CP932 byte budget failed'; END IF;
    BEGIN
        PERFORM jis_ext.octet_length_cp932('A😀Z');
        RAISE EXCEPTION 'unsupported scalar accepted';
    EXCEPTION WHEN untranslatable_character THEN NULL;
    END;
    BEGIN
        PERFORM jis_ext.fits_cp932('', -1);
        RAISE EXCEPTION 'negative byte budget accepted';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
END
$$;

DO $$
BEGIN
    IF (SELECT count(*) FROM jis_ext.audit(ARRAY[]::text[], '0208')) <> 0
       OR (SELECT count(*) FROM jis_ext.audit('[0:2]={日本,NULL,日😀😀}'::text[], '0208')) <> 3
       OR NOT EXISTS (SELECT FROM jis_ext.audit('[0:2]={日本,NULL,日😀😀}'::text[], '0208')
                      WHERE input_index=0 AND valid AND invalid_count=0 AND first_invalid_utf8_byte_position=0)
       OR NOT EXISTS (SELECT FROM jis_ext.audit('[0:2]={日本,NULL,日😀😀}'::text[], '0208')
                      WHERE input_index=1 AND valid IS NULL AND invalid_count IS NULL)
       OR NOT EXISTS (SELECT FROM jis_ext.audit('[0:2]={日本,NULL,日😀😀}'::text[], '0208')
                      WHERE input_index=2 AND NOT valid AND invalid_count=2
                            AND first_invalid_scalar_position=2 AND first_invalid_utf8_byte_position=4)
       OR NOT EXISTS (SELECT FROM jis_ext.audit(ARRAY[U&'か\309A😀'], '0213')
                      WHERE first_invalid_scalar_position=3 AND first_invalid_utf8_byte_position=7)
    THEN RAISE EXCEPTION 'batch audit failed'; END IF;
    BEGIN
        PERFORM * FROM jis_ext.audit(ARRAY[['日','本']], '0208');
        RAISE EXCEPTION 'multidimensional array accepted';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
END
$$;

DO $$
BEGIN
    IF encode(jis_ext.encode_cp932('Aｶﾞ'), 'hex') <> '41b6de'
       OR jis_ext.decode_cp932(decode('41b6de', 'hex')) <> 'Aｶﾞ'
       OR jis_ext.decode_cp932(jis_ext.encode_cp932('髙①～' || chr(57344))) <> ('髙①～' || chr(57344))
       OR jis_ext.first_invalid_cp932(decode('41827f', 'hex')) <> 2
       OR jis_ext.first_invalid_cp932(decode('4182', 'hex')) <> 2
       OR jis_ext.first_invalid_cp932(decode('4100', 'hex')) <> 2
       OR jis_ext.first_invalid_cp932(decode('4180', 'hex')) <> 2
       OR jis_ext.first_invalid_cp932(decode('41b6de', 'hex')) <> 0
       OR octet_length(jis_ext.encode_cp932('')) <> 0
       OR jis_ext.decode_cp932(decode('', 'hex')) <> ''
    THEN RAISE EXCEPTION 'CP932 conversion failed'; END IF;
    BEGIN
        PERFORM jis_ext.decode_cp932(decode('0082', 'hex'));
        RAISE EXCEPTION 'invalid input was decoded';
    EXCEPTION WHEN character_not_in_repertoire THEN NULL;
    END;
    BEGIN
        PERFORM jis_ext.encode_cp932('〜');
        RAISE EXCEPTION 'one-way alias was encoded';
    EXCEPTION WHEN untranslatable_character THEN NULL;
    END;
END
$$;

DO $$
BEGIN
    IF NOT EXISTS (SELECT FROM jis_ext.inspect_unit('A')
                   WHERE unicode_scalars=ARRAY[65] AND repertoire_mask=32
                     AND jis0208_level=-1 AND jis0213_plane=0 AND cp932_code=65)
       OR NOT EXISTS (SELECT FROM jis_ext.inspect_unit(U&'か\309A')
                   WHERE unicode_scalars=ARRAY[12363,12442] AND repertoire_mask=4
                     AND jis0208_level=-1 AND jis0213_plane=1 AND cp932_code IS NULL)
       OR NOT EXISTS (SELECT FROM jis_ext.inspect_unit('亜')
                   WHERE jis0208_level=1 AND jis0213_plane=1 AND cp932_code=34975)
    THEN RAISE EXCEPTION 'inspect_unit failed'; END IF;
END
$$;

DO $$
BEGIN
    IF NOT EXISTS (SELECT FROM jis_ext.preview_replace_from_json('A😀', '0208', '{"😀":"丸"}', true)
                   WHERE scalar_position=2 AND utf8_byte_position=2 AND original='😀' AND replacement='丸' AND status='mapped')
       OR NOT EXISTS (SELECT FROM jis_ext.preview_replace_from_json('葛' || chr(917760), '0208',
                       jsonb_build_object('葛' || chr(917760), '葛'))
                       WHERE scalar_count=2 AND replacement='葛' AND status='mapped')
       OR NOT EXISTS (SELECT FROM jis_ext.preview_replace_from_json('😀', '0208', '{"😀":"😺","😺":"丸"}')
                      WHERE replacement='😺' AND status='invalid_replacement')
       OR NOT EXISTS (SELECT FROM jis_ext.preview_replace_from_json('😀', '0208', '{}')
                      WHERE replacement IS NULL AND status='unmapped')
       OR EXISTS (SELECT FROM jis_ext.preview_replace_from_json('亜', '0208', '{"亜":"丸"}'))
       OR EXISTS (SELECT FROM jis_ext.preview_replace_from_json(U&'か\309A', '0213', '{}'))
       OR EXISTS (SELECT FROM jis_ext.preview_replace_from_json('😀', '0208', '{}', false, 0))
    THEN RAISE EXCEPTION 'replacement preview failed'; END IF;
    BEGIN
        PERFORM * FROM jis_ext.preview_replace_from_json('😀', '0208', '{"😀":{"nested":true}}');
        RAISE EXCEPTION 'nested value accepted';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
    BEGIN
        PERFORM * FROM jis_ext.preview_replace_from_json('😀', '0208', '{"": "丸"}');
        RAISE EXCEPTION 'empty key accepted';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
END
$$;

DO $$
BEGIN
    IF NOT EXISTS (SELECT FROM jis_ext.audit(ARRAY[repeat('A',577)||'日😀'], '0208', true)
                   WHERE invalid_count=1 AND first_invalid_scalar_position=579 AND first_invalid_utf8_byte_position=581)
       OR NOT EXISTS (SELECT FROM jis_ext.audit(ARRAY[repeat('A',577)||'日😀'], 'cp932')
                   WHERE invalid_count=1 AND first_invalid_scalar_position=579 AND first_invalid_utf8_byte_position=581)
       OR NOT EXISTS (SELECT FROM jis_ext.audit(ARRAY[repeat('A',577)||'日😀'], '0208')
                   WHERE invalid_count=578 AND first_invalid_scalar_position=1 AND first_invalid_utf8_byte_position=1)
    THEN RAISE EXCEPTION 'incorrect ASCII audit results or offsets'; END IF;
END
$$;

DO $$
BEGIN
  IF jis_ext.clip_cp932(value => '日A本', max_bytes => 4) IS DISTINCT FROM '日A'
     OR NOT EXISTS (SELECT FROM jis_ext.diagnose_cp932(max_bytes => 4, value => '日A本')
                    WHERE status='byte_limit' AND scalar_position=3 AND utf8_byte_position=5)
     OR to_regprocedure('jis_ext.preview_replace_from_json(text,text,jsonb,boolean,integer)') IS NULL
  THEN RAISE EXCEPTION 'public API name or named arguments mismatch'; END IF;
END
$$;
SELECT 'public API names and named arguments verified' AS result;

BEGIN;
CREATE TEMP TABLE scan_ascii_fixture(v text);
ALTER TABLE scan_ascii_fixture ALTER COLUMN v SET STORAGE EXTERNAL;
INSERT INTO scan_ascii_fixture VALUES (repeat('a', 90001) || U&'か\309A' || repeat('b', 17) || '😀');
DO $$
DECLARE val text := (SELECT v FROM scan_ascii_fixture);
DECLARE sample text := '日' || repeat('x', 9) || '😀' || repeat('z', 8) || '😀';
BEGIN
  IF NOT EXISTS (SELECT FROM jis_ext.scan(val,'0213',true,true,1)
                 WHERE scalar_position=90021 AND utf8_byte_position=90025 AND unit='😀')
     OR NOT EXISTS (SELECT FROM jis_ext.scan(sample,'cp932',false,true,1)
                    WHERE scalar_position=11 AND utf8_byte_position=13 AND unit='😀')
     OR NOT EXISTS (SELECT FROM jis_ext.scan(sample,'0208',false,true,1)
                    WHERE scalar_position=2 AND utf8_byte_position=4 AND unit='x')
     OR EXISTS (SELECT FROM jis_ext.scan(sample,'0213',true,true,0))
     OR (SELECT count(*) FROM jis_ext.scan('ABCDEFGH','0213',true,false,8)) <> 8
  THEN RAISE EXCEPTION 'ASCII scan changed positions, limit or repertoire'; END IF;
END
$$;
ROLLBACK;
SELECT 'ASCII scan regression passed' AS result;
