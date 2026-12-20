BEGIN;
CREATE TABLE custom_filter_tokens (token text, visible boolean);
INSERT INTO custom_filter_tokens VALUES
    ('葛',true),(U&'葛\+0E0100',true),(U&'か\309A',true),
    ('a',true),('ab',true),('bc',true),('😀',false),(NULL,true),('',true);
DO $$
DECLARE sample text := U&'葛\+0E0100Xか\309Aabc😀';
BEGIN
  IF jis_ext.keep_chars_in_charset(sample,'custom_filter_tokens','token')
       IS DISTINCT FROM U&'葛\+0E0100か\309Aab😀'
     OR jis_ext.drop_chars_in_charset(sample,'custom_filter_tokens','token') IS DISTINCT FROM 'Xc'
     OR jis_ext.keep_chars_in_charset('か','custom_filter_tokens','token') IS DISTINCT FROM ''
     OR jis_ext.drop_chars_in_charset('ab','custom_filter_tokens','token') IS DISTINCT FROM ''
     OR jis_ext.keep_chars_in_charset(NULL,'custom_filter_tokens','token') IS NOT NULL
     OR jis_ext.keep_chars_in_charset('','custom_filter_tokens','token') IS DISTINCT FROM ''
  THEN RAISE EXCEPTION 'longest custom charset filter produced unexpected output'; END IF;
  IF jis_ext.keep_chars_in_charset(repeat('aX',5000),'custom_filter_tokens','token') <> repeat('a',5000)
     OR jis_ext.drop_chars_in_charset(repeat('aX',5000),'custom_filter_tokens','token') <> repeat('X',5000)
  THEN RAISE EXCEPTION 'TOAST-sized filtered result does not match'; END IF;
END $$;
DO $$
DECLARE a text[]:='[-1:2]={abc,NULL,"",😀あ}'::text[]; t text:=U&'葛\+0E0100Xか\309Aabc😀';
BEGIN
  IF jis_ext.keep_batch_in_charset(a,'custom_filter_tokens','token') IS DISTINCT FROM '[-1:2]={ab,NULL,"",😀}'::text[] OR
     jis_ext.drop_batch_in_charset(a,'custom_filter_tokens','token') IS DISTINCT FROM '[-1:2]={c,NULL,"",あ}'::text[] OR
     jis_ext.drop_batch_in_charset('{}','custom_filter_tokens','token') IS DISTINCT FROM '{}'::text[] OR
     jis_ext.drop_batch_in_charset(NULL,'custom_filter_tokens','token') IS NOT NULL
    THEN RAISE EXCEPTION 'unexpected batch filter'; END IF;
  IF (SELECT array_agg(scalar_position ORDER BY scalar_position) FROM jis_ext.scan_charset(t,'custom_filter_tokens','token'))
       IS DISTINCT FROM ARRAY[3,8] OR
     (SELECT array_agg(utf8_byte_position ORDER BY scalar_position) FROM jis_ext.scan_charset(t,'custom_filter_tokens','token'))
       IS DISTINCT FROM ARRAY[8,17] OR
     (SELECT array_agg(unit ORDER BY scalar_position) FROM jis_ext.scan_charset(t,'custom_filter_tokens','token',false,3))
       IS DISTINCT FROM ARRAY[U&'葛\+0E0100','X',U&'か\309A'] OR
     EXISTS(SELECT FROM jis_ext.scan_charset(t,'custom_filter_tokens','token',false,0))
    THEN RAISE EXCEPTION 'custom scan offsets or limits'; END IF;
  BEGIN PERFORM * FROM jis_ext.scan_charset('','custom_filter_tokens','token',false,10001);
    RAISE EXCEPTION 'oversized limit accepted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN PERFORM jis_ext.keep_batch_in_charset(ARRAY[['a'],['b']],'custom_filter_tokens','token');
    RAISE EXCEPTION 'multidimensional accepted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
END $$;
CREATE ROLE jis_custom_filter_reader;
GRANT USAGE ON SCHEMA jis_ext TO jis_custom_filter_reader;
ALTER TABLE custom_filter_tokens ENABLE ROW LEVEL SECURITY;
CREATE POLICY custom_visible ON custom_filter_tokens TO jis_custom_filter_reader USING (visible);
SET ROLE jis_custom_filter_reader;
DO $$
BEGIN
  BEGIN PERFORM jis_ext.keep_batch_in_charset('{}','custom_filter_tokens','token');
    RAISE EXCEPTION 'empty batch bypassed ACL'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM * FROM jis_ext.scan_charset('','custom_filter_tokens','token',true,0);
    RAISE EXCEPTION 'zero limit bypassed ACL'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN
    PERFORM jis_ext.drop_chars_in_charset('','custom_filter_tokens','token');
    RAISE EXCEPTION 'empty input bypassed ACL';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END $$;
RESET ROLE;
GRANT SELECT (token) ON custom_filter_tokens TO jis_custom_filter_reader;
SET ROLE jis_custom_filter_reader;
DO $$
BEGIN
  IF jis_ext.keep_batch_in_charset(ARRAY['ab😀'],'custom_filter_tokens','token') IS DISTINCT FROM ARRAY['ab'] OR
     (SELECT unit FROM jis_ext.scan_charset('ab😀','custom_filter_tokens','token')) IS DISTINCT FROM '😀' OR
     jis_ext.drop_chars_in_charset('ab😀','custom_filter_tokens','token') IS DISTINCT FROM '😀'
     OR jis_ext.keep_chars_in_charset('ab😀','custom_filter_tokens','token') IS DISTINCT FROM 'ab'
  THEN RAISE EXCEPTION 'filter failed to honor row visibility'; END IF;
END $$;
RESET ROLE;
ROLLBACK;
