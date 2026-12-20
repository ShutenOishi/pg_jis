-- Even an ICU collation that considers distinct byte sequences equal must
-- not silently normalize a custom table's keys or input text.
\set require_icu false
\getenv require_icu PG_JIS_REQUIRE_ICU
BEGIN;
SELECT set_config('pg_jis_test.require_icu', :'require_icu', true);
CREATE SCHEMA jis_collation_test;
DO $$
DECLARE
  collated_equal boolean;
BEGIN
  BEGIN
    CREATE COLLATION jis_collation_test.fold
        (provider=icu, locale='und-u-ks-level1', deterministic=false);
  EXCEPTION WHEN feature_not_supported THEN
    IF current_setting('pg_jis_test.require_icu', true)::boolean THEN RAISE; END IF;
    RAISE NOTICE 'SKIP: this PostgreSQL build does not have ICU collations';
    RETURN;
  END;
  SELECT 'A' COLLATE jis_collation_test.fold = 'a' INTO collated_equal;
  IF NOT collated_equal THEN
    RAISE EXCEPTION 'test collation did not equate case variants';
  END IF;

  CREATE TABLE jis_collation_test.charset(token text COLLATE jis_collation_test.fold);
  INSERT INTO jis_collation_test.charset VALUES ('A'),('が'),(U&'葛\+0E0100');
  IF NOT jis_ext.is_in_charset('A' COLLATE jis_collation_test.fold, 'jis_collation_test.charset','token')
     OR jis_ext.is_in_charset('a' COLLATE jis_collation_test.fold, 'jis_collation_test.charset','token')
     OR jis_ext.is_in_charset(U&'か\3099' COLLATE jis_collation_test.fold, 'jis_collation_test.charset','token')
     OR jis_ext.is_in_charset('葛' COLLATE jis_collation_test.fold, 'jis_collation_test.charset','token')
     OR convert_to(jis_ext.keep_chars_in_charset(U&'aAか\3099が葛葛\+0E0100' COLLATE jis_collation_test.fold,
             'jis_collation_test.charset','token'),'UTF8') <> convert_to(U&'Aが葛\+0E0100','UTF8')
  THEN RAISE EXCEPTION 'custom charset treated distinct inputs as equal'; END IF;

  CREATE TABLE jis_collation_test.mapping
      (src text COLLATE jis_collation_test.fold, dst text COLLATE jis_collation_test.fold);
  INSERT INTO jis_collation_test.mapping VALUES ('A','甲'),('a','乙'),('が','丙'),(U&'か\3099','丁');
  IF convert_to(jis_ext.replace_from_table(U&'Aaがか\3099' COLLATE jis_collation_test.fold,
           'jis_collation_test.mapping','src','dst'),'UTF8') <> convert_to('甲乙丙丁','UTF8')
     OR (SELECT issue_groups FROM jis_ext.audit_map_table('jis_collation_test.mapping','src','dst')
         WHERE issue='summary') <> 0
     OR (SELECT count(*) FROM jis_ext.prepare_map_rows('jis_collation_test.mapping','src','dst')) <> 4
     OR jis_ext.is_0208(U&'か\3099' COLLATE jis_collation_test.fold)
  THEN RAISE EXCEPTION 'JIS, mapping or audit behavior changed under collation'; END IF;
  RAISE NOTICE 'PASS: exact charset and mapping semantics under nondeterministic ICU collation';
END $$;
ROLLBACK;
