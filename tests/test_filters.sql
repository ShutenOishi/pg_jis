DO $$
DECLARE pair text := U&'\304B\309A';
DECLARE ivs text := U&'\845B\+0E0100';
BEGIN
  IF jis_ext.keep_chars('ABCDEFGHI日😀A本', '0208') <> '日本' OR
     jis_ext.drop_chars('ABCDEFGHI日😀A本', '0208') <> 'ABCDEFGHI😀A' OR
     jis_ext.keep_chars('ABCDEFGHI日😀A本', '0208', true) <> 'ABCDEFGHI日A本' OR
     jis_ext.drop_chars('ABCDEFGHI日😀A本', '0208', true) <> '😀' THEN RAISE EXCEPTION 'mixed JIS0208 filtering'; END IF;
  IF jis_ext.keep_chars('ｶﾞABC', 'cp932') <> 'ｶﾞABC' OR
     jis_ext.drop_chars('ｶﾞABC', 'cp932') <> '' OR
     jis_ext.keep_chars('😀😺', 'cp932') <> '' OR
     jis_ext.drop_chars('😀😺', 'cp932') <> '😀😺' THEN RAISE EXCEPTION 'full matches and full misses'; END IF;
  IF jis_ext.keep_chars(pair || '😀日', '0213') <> pair || '日' OR
     jis_ext.drop_chars(pair || '😀日', '0213') <> '😀' OR
     jis_ext.keep_chars(pair, '0208') <> U&'\304B' OR
     jis_ext.drop_chars(pair, '0208') <> U&'\309A' THEN RAISE EXCEPTION 'JIS X 0213 pair integrity'; END IF;
  IF jis_ext.keep_chars(ivs, '0208') <> U&'\845B' OR
     jis_ext.drop_chars(ivs, '0208') <> U&'\+0E0100' THEN RAISE EXCEPTION 'IVS scalar classification'; END IF;
  IF jis_ext.keep_chars('', '0208') <> '' OR jis_ext.drop_chars('', '0208') <> '' OR
     jis_ext.keep_chars(NULL, '0208') IS NOT NULL OR jis_ext.drop_chars(NULL, '0208') IS NOT NULL OR
     jis_ext.keep_chars('日', NULL) IS NOT NULL THEN RAISE EXCEPTION 'empty or NULL filtering'; END IF;
  BEGIN PERFORM jis_ext.keep_chars('', 'unknown'); RAISE EXCEPTION 'invalid profile accepted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  IF jis_ext.keep_chars(repeat('a',65536) || '日😀' || repeat('本',10000), 'cp932') <>
     repeat('a',65536) || '日' || repeat('本',10000) THEN RAISE EXCEPTION 'long filtering'; END IF;
END $$;
