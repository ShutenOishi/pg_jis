BEGIN;
CREATE SCHEMA jis_charset_test;
CREATE TABLE jis_charset_test."odd table" ("char"";drop table x" varchar, visible boolean);
INSERT INTO jis_charset_test."odd table" VALUES
    ('日', true), ('日本', true), ('本', false), ('ひら', true),
    (U&'\304B\309A', true), ('😀', true), ('日本', true), ('', true), (NULL, true);
DO $$
DECLARE d record;
BEGIN
  IF jis_ext.is_in_charset(U&'日本\304B\309A😀', 'jis_charset_test."odd table"', 'char";drop table x') IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'exact longest sequences failed';
  END IF;
  IF jis_ext.is_in_charset(U&'\304B', 'jis_charset_test."odd table"', 'char";drop table x') IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'sequence implicitly normalized';
  END IF;
  SELECT * INTO d FROM jis_ext.diagnose_charset('日本A😀B', 'jis_charset_test."odd table"', 'char";drop table x');
  IF ROW(d.ok,d.invalid_count,d.first_invalid_scalar_position,d.first_invalid_utf8_byte_position) IS DISTINCT FROM ROW(false,2,3,7) THEN
    RAISE EXCEPTION 'incorrect diagnostics: %',d;
  END IF;
  IF jis_ext.is_in_charset(NULL, 'jis_charset_test."odd table"', 'char";drop table x') IS NOT NULL THEN
    RAISE EXCEPTION 'NULL input accepted';
  END IF;
  BEGIN
    PERFORM jis_ext.is_in_charset('日', 'jis_charset_test."odd table"', 'x); DROP TABLE anything; --');
    RAISE EXCEPTION 'hostile column input did not error';
  EXCEPTION WHEN undefined_column THEN NULL; END;
END $$;

CREATE TABLE jis_charset_test.overlap(s text);
INSERT INTO jis_charset_test.overlap VALUES ('a'), ('ab'), ('bc');
DO $$
BEGIN
  IF jis_ext.is_in_charset('abc', 'jis_charset_test.overlap', 's') OR
     NOT jis_ext.is_in_charset('aab', 'jis_charset_test.overlap', 's') THEN
    RAISE EXCEPTION 'longest consumption was not used';
  END IF;
END $$;

CREATE TABLE jis_charset_test.empty(s text);
INSERT INTO jis_charset_test.empty VALUES (''), (NULL);
DO $$
BEGIN
  IF NOT jis_ext.is_in_charset('', 'jis_charset_test.empty', 's') OR
     jis_ext.is_in_charset('日', 'jis_charset_test.empty', 's') THEN
    RAISE EXCEPTION 'empty set mishandled';
  END IF;
END $$;
INSERT INTO jis_charset_test.empty VALUES (repeat('あ',10000));
DO $$
BEGIN
  BEGIN PERFORM jis_ext.is_in_charset('日', 'jis_charset_test.empty', 's');
    RAISE EXCEPTION 'oversize entry accepted';
  EXCEPTION WHEN program_limit_exceeded THEN NULL; END;
END $$;

CREATE ROLE jis_charset_reader;
GRANT USAGE ON SCHEMA jis_ext, jis_charset_test TO jis_charset_reader;
ALTER TABLE jis_charset_test."odd table" ENABLE ROW LEVEL SECURITY;
CREATE POLICY visible_only ON jis_charset_test."odd table" TO jis_charset_reader USING (visible);
SET ROLE jis_charset_reader;
DO $$
BEGIN
  BEGIN PERFORM jis_ext.is_in_charset('日', 'jis_charset_test."odd table"', 'char";drop table x');
    RAISE EXCEPTION 'read without grant succeeded';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;
GRANT SELECT ("char"";drop table x") ON jis_charset_test."odd table" TO jis_charset_reader;
SET ROLE jis_charset_reader;
DO $$
BEGIN
  IF NOT jis_ext.is_in_charset('日本', 'jis_charset_test."odd table"', 'char";drop table x') OR
     jis_ext.is_in_charset('本', 'jis_charset_test."odd table"', 'char";drop table x') THEN
    RAISE EXCEPTION 'RLS restriction was not honored';
  END IF;
END $$;
RESET ROLE;
ROLLBACK;

BEGIN;
CREATE SCHEMA jis_charset_boundary;
CREATE TABLE jis_charset_boundary.parent(s text);
CREATE TABLE jis_charset_boundary.child() INHERITS (jis_charset_boundary.parent);
INSERT INTO jis_charset_boundary.parent VALUES ('甲');
INSERT INTO jis_charset_boundary.child VALUES ('乙');
CREATE VIEW jis_charset_boundary.as_view AS SELECT s FROM jis_charset_boundary.parent;
DO $$
BEGIN
  IF NOT jis_ext.is_in_charset('甲','jis_charset_boundary.parent','s')
     OR jis_ext.is_in_charset('乙','jis_charset_boundary.parent','s')
  THEN RAISE EXCEPTION 'charset did not restrict to the selected table'; END IF;
  BEGIN
    PERFORM jis_ext.is_in_charset('甲','jis_charset_boundary.as_view','s');
    RAISE EXCEPTION 'view accepted as charset table';
  EXCEPTION WHEN wrong_object_type THEN NULL; END;
END $$;
INSERT INTO jis_charset_boundary.parent VALUES ('乙');
DO $$
BEGIN
  IF NOT jis_ext.is_in_charset('乙','jis_charset_boundary.parent','s')
  THEN RAISE EXCEPTION 'charset did not see updated table snapshot'; END IF;
END $$;
ROLLBACK;
