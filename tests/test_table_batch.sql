BEGIN;
CREATE TEMP TABLE batch_map (src text, dst text);
INSERT INTO batch_map VALUES ('日','本'), ('本','木'), ('😀','髙'), ('髙','高'), ('日本','日');

DO $$
DECLARE
    inputs text[] := '[-2:3]={日本,本,NULL,"",😀,A}';
    result text[];
    expected text[];
BEGIN
    result := jis_ext.replace_batch_from_table(inputs, 'batch_map', 'src', 'dst', true);
    SELECT array_agg(jis_ext.replace_from_table(v, 'batch_map', 'src', 'dst', true) ORDER BY n)
      INTO expected FROM unnest(inputs) WITH ORDINALITY AS q(v,n);
    IF NOT (result[-2] = '木' AND result[-1] = '木' AND result[0] IS NULL
            AND result[1] = '' AND result[2] = '高' AND result[3] = 'A')
       OR array_dims(result) <> '[-2:3]'
       OR ARRAY[result[-2],result[-1],result[0],result[1],result[2],result[3]] IS DISTINCT FROM expected
       OR jis_ext.replace_batch_from_table(ARRAY[]::text[], 'batch_map','src','dst') <> ARRAY[]::text[]
       OR jis_ext.replace_batch_from_table(NULL, 'batch_map','src','dst') IS NOT NULL
       OR jis_ext.replace_batch_from_table(ARRAY['本','😀'], 'batch_map','src','dst') <> ARRAY['木','髙']
       OR jis_ext.degrade_batch_from_table(ARRAY['日','😀',NULL], 'batch_map','src','dst','0208',false,true)
          IS DISTINCT FROM ARRAY['木','高',NULL] THEN
        RAISE EXCEPTION 'batch output, validation, or subscripts differ';
    END IF;
    BEGIN
        PERFORM jis_ext.replace_batch_from_table(ARRAY[['日'],['本']], 'batch_map','src','dst');
        RAISE EXCEPTION 'multidimensional input was accepted';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
    BEGIN
        PERFORM jis_ext.replace_batch_from_table(array_fill('日'::text, ARRAY[10001]), 'batch_map','src','dst');
        RAISE EXCEPTION 'element cap was not applied';
    EXCEPTION WHEN program_limit_exceeded THEN NULL;
    END;
END $$;

INSERT INTO batch_map VALUES ('Z','Z');

DO $$
BEGIN
    BEGIN
        PERFORM jis_ext.replace_batch_from_table(ARRAY[]::text[], 'batch_map', 'src','dst',true);
        RAISE EXCEPTION 'unused loop was accepted';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
END $$;

TRUNCATE batch_map;
INSERT INTO batch_map VALUES ('x',repeat('a',4096));

DO $$
BEGIN
    BEGIN
        PERFORM jis_ext.replace_batch_from_table(ARRAY[repeat('x',2049)], 'batch_map','src','dst');
        RAISE EXCEPTION 'per-item output cap was not applied';
    EXCEPTION WHEN program_limit_exceeded THEN NULL;
    END;
    BEGIN
        PERFORM jis_ext.replace_batch_from_table(array_fill(repeat('x',2048),ARRAY[5]), 'batch_map','src','dst');
        RAISE EXCEPTION 'total-output cap was not applied';
    EXCEPTION WHEN program_limit_exceeded THEN NULL;
    END;
END $$;

CREATE SCHEMA jis_batch_acl_test;
CREATE TABLE jis_batch_acl_test.map (src text, dst text);
INSERT INTO jis_batch_acl_test.map VALUES ('日','本'), ('本','木');
CREATE ROLE jis_batch_acl_reader NOLOGIN;
GRANT USAGE ON SCHEMA jis_batch_acl_test, jis_ext TO jis_batch_acl_reader;
GRANT SELECT (src) ON jis_batch_acl_test.map TO jis_batch_acl_reader;
SET LOCAL ROLE jis_batch_acl_reader;
DO $$
BEGIN
    BEGIN
        PERFORM jis_ext.replace_batch_from_table(ARRAY['日'], 'jis_batch_acl_test.map','src','dst');
        RAISE EXCEPTION 'missing column privilege was ignored';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END $$;
RESET ROLE;
GRANT SELECT (dst) ON jis_batch_acl_test.map TO jis_batch_acl_reader;
ALTER TABLE jis_batch_acl_test.map ENABLE ROW LEVEL SECURITY;
CREATE POLICY batch_visible ON jis_batch_acl_test.map FOR SELECT TO jis_batch_acl_reader USING (src = '日');
SET LOCAL ROLE jis_batch_acl_reader;
DO $$
BEGIN
    IF jis_ext.replace_batch_from_table(ARRAY['日','本'], 'jis_batch_acl_test.map','src','dst',true)
       IS DISTINCT FROM ARRAY['本','本'] THEN
        RAISE EXCEPTION 'row-level security was ignored';
    END IF;
END $$;
RESET ROLE;
ROLLBACK;
SELECT 'table-batch regression passed' AS result;
