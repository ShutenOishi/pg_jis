BEGIN;
CREATE TEMP TABLE batch_chars(entry text, visible boolean);
INSERT INTO batch_chars VALUES ('日本',true), ('か゚',true), ('秘',false);
DO $$
BEGIN
  IF EXISTS (
   SELECT FROM jis_ext.diagnose_charset_batch('[2:5]={日本,NULL,日本😀,か゚}'::text[], 'batch_chars','entry') b
   CROSS JOIN LATERAL jis_ext.diagnose_charset(('[2:5]={日本,NULL,日本😀,か゚}'::text[])[b.input_index], 'batch_chars','entry') d
   WHERE ROW(b.ok,b.invalid_count,b.first_invalid_scalar_position,b.first_invalid_utf8_byte_position) IS DISTINCT FROM ROW(d.ok,d.invalid_count,d.first_invalid_scalar_position,d.first_invalid_utf8_byte_position)
  ) OR (SELECT array_agg(input_index) FROM jis_ext.diagnose_charset_batch('[2:5]={日本,NULL,日本😀,か゚}'::text[],'batch_chars','entry')) <> ARRAY[2,3,4,5] THEN RAISE EXCEPTION 'batch not equivalent'; END IF;
  IF (SELECT invalid_count FROM jis_ext.diagnose_charset_batch(ARRAY['日本😀'],'batch_chars','entry')) IS DISTINCT FROM 1
     OR (SELECT first_invalid_utf8_byte_position FROM jis_ext.diagnose_charset_batch(ARRAY['日本😀'],'batch_chars','entry')) IS DISTINCT FROM 7
     OR (SELECT count(*) FROM jis_ext.diagnose_charset_batch(ARRAY[]::text[],'batch_chars','entry')) <> 0 THEN RAISE EXCEPTION 'boundary'; END IF;
  BEGIN PERFORM jis_ext.diagnose_charset_batch(ARRAY[['日本']],'batch_chars','entry'); RAISE EXCEPTION 'matrix accepted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN PERFORM jis_ext.diagnose_charset_batch(array_fill('日'::text,ARRAY[100001]),'batch_chars','entry'); RAISE EXCEPTION 'row cap not enforced'; EXCEPTION WHEN program_limit_exceeded THEN NULL; END;
END $$;
CREATE ROLE jis_charset_batch_reader;
GRANT USAGE ON SCHEMA jis_ext TO jis_charset_batch_reader;
ALTER TABLE batch_chars ENABLE ROW LEVEL SECURITY;
CREATE POLICY visible_batch_chars ON batch_chars FOR SELECT TO jis_charset_batch_reader USING (visible);
SET ROLE jis_charset_batch_reader;
DO $$ BEGIN
  BEGIN PERFORM jis_ext.diagnose_charset_batch(ARRAY[]::text[],'batch_chars','entry'); RAISE EXCEPTION 'ACL bypass'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;
GRANT SELECT(entry) ON batch_chars TO jis_charset_batch_reader;
SET ROLE jis_charset_batch_reader;
DO $$ BEGIN
  IF NOT row_security_active('batch_chars') OR (SELECT array_agg(ok ORDER BY input_index) FROM jis_ext.diagnose_charset_batch(ARRAY['日本','秘'],'batch_chars','entry')) IS DISTINCT FROM ARRAY[true,false] THEN RAISE EXCEPTION 'RLS mismatch'; END IF;
END $$;
RESET ROLE;
ROLLBACK;

BEGIN;
CREATE TEMP TABLE charset_oversize_fixture(token text);
DO $$
BEGIN
  BEGIN
    PERFORM * FROM jis_ext.diagnose_charset_batch(
      ARRAY[repeat('A', 32 * 1024 * 1024)], 'charset_oversize_fixture', 'token');
    RAISE EXCEPTION 'over-budget charset batch was accepted';
  EXCEPTION WHEN program_limit_exceeded THEN NULL;
  END;
END
$$;
ROLLBACK;
