DO $$
BEGIN
    IF jis_ext.clip_cp932('日A本', 4) <> '日A'
       OR jis_ext.clip_cp932('日A本', 2) <> '日'
       OR jis_ext.clip_cp932('日A本', 1) <> ''
       OR jis_ext.clip_cp932('ABCDEFGHI日', 5) <> 'ABCDE'
       OR jis_ext.clip_cp932('ABCDEFGHI日', 10) <> 'ABCDEFGHI'
       OR jis_ext.clip_cp932('ｶﾞ日', 2) <> 'ｶﾞ'
       OR jis_ext.clip_cp932('ｶﾞ日', 4) <> 'ｶﾞ日'
       OR jis_ext.clip_cp932('日😀', 2) <> '日'
       OR jis_ext.clip_cp932('日A😀', 2) <> '日'
       OR jis_ext.clip_cp932('😀', 0) <> ''
       OR jis_ext.clip_cp932('', 17) <> ''
       OR jis_ext.clip_cp932('日😀', 0) <> ''
       OR jis_ext.clip_cp932(NULL, 2) IS NOT NULL
       OR jis_ext.clip_cp932('日', NULL) IS NOT NULL THEN
        RAISE EXCEPTION 'CP932 clipping boundary mismatch';
    END IF;
    BEGIN
        PERFORM jis_ext.clip_cp932('日😀', 3);
        RAISE EXCEPTION 'unsupported content within window accepted';
    EXCEPTION WHEN untranslatable_character THEN NULL; END;
    BEGIN
        PERFORM jis_ext.clip_cp932('', -1);
        RAISE EXCEPTION 'negative width accepted';
    EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
END $$;

BEGIN;
CREATE TEMP TABLE clip_toast (v text);
ALTER TABLE clip_toast ALTER COLUMN v SET STORAGE EXTERNAL;
INSERT INTO clip_toast VALUES (repeat('a', 90000) || '日本');
DO $$
DECLARE item text;
BEGIN
    SELECT v INTO item FROM clip_toast;
    IF jis_ext.clip_cp932(item, 90003) <> repeat('a',90000) || '日'
       OR jis_ext.clip_cp932(item, 90004) <> item
       OR jis_ext.clip_cp932(item, 0) <> '' THEN
        RAISE EXCEPTION 'TOAST boundary mismatch';
    END IF;
END $$;
ROLLBACK;
