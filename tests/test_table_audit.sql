BEGIN;
CREATE SCHEMA jis_audit_test;
CREATE TABLE jis_audit_test."rules t" ("from;" text, "to" varchar, visible boolean DEFAULT true);
INSERT INTO jis_audit_test."rules t" VALUES
    ('a','b'), ('a','b'), ('b','a'), ('c','c'), ('x','y'), ('x','z'),
    (NULL,'a'), ('','a'), ('nullto',NULL), ('w',''), (repeat('j',257),'v'),
    ('during','a plus'), ('prefix','prefix retained');
DO $$
DECLARE issues text[];
DECLARE total integer;
BEGIN
  SELECT array_agg(issue ORDER BY issue COLLATE "C") INTO issues
    FROM jis_ext.audit_map_table('jis_audit_test."rules t"', 'from;', 'to') WHERE issue <> 'summary';
  IF issues IS DISTINCT FROM ARRAY['conflicting_key','cycle','cycle','duplicate','empty_key','null_key','null_value','oversize_key','self_cycle']::text[] THEN
    RAISE EXCEPTION 'wrong findings: %', issues;
  END IF;
  SELECT issue_groups INTO total FROM jis_ext.audit_map_table('jis_audit_test."rules t"', 'from;', 'to', 0) WHERE issue = 'summary' AND NOT usable;
  IF total IS DISTINCT FROM 9 THEN RAISE EXCEPTION 'wrong limited total: %', total; END IF;
  IF (SELECT count(*) FROM jis_ext.audit_map_table('jis_audit_test."rules t"', 'from;', 'to', 1)) <> 2 THEN RAISE EXCEPTION 'issue example limit wrong'; END IF;
  BEGIN PERFORM jis_ext.prepare_map_rows('jis_audit_test."rules t"', 'from;', 'to');
    RAISE EXCEPTION 'bad map accepted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN PERFORM jis_ext.audit_map_table('jis_audit_test."rules t"', 'x;DROP SCHEMA test;--','to');
    RAISE EXCEPTION 'invalid identifier accepted';
  EXCEPTION WHEN undefined_column THEN NULL; END;
END $$;
CREATE TABLE jis_audit_test.clean(s text,t text, visible boolean DEFAULT true);
INSERT INTO jis_audit_test.clean VALUES ('b','c',true), ('a','b',true), ('a','b',true), ('z','',true), ('hidden','hidden',false);
CREATE TABLE jis_audit_test.charset(s text);
INSERT INTO jis_audit_test.charset VALUES ('日'), ('日'), ('B');
DO $$
BEGIN
  IF (SELECT array_agg(source_key ORDER BY source_key COLLATE "C")
      FROM jis_ext.prepare_charset_rows('jis_audit_test.charset','s')) IS DISTINCT FROM ARRAY['B','日']::text[] OR
     NOT (SELECT usable FROM jis_ext.audit_charset_table('jis_audit_test.charset','s',0))
  THEN RAISE EXCEPTION 'structured charset or harmless duplicate failed'; END IF;
END $$;
CREATE ROLE jis_audit_reader;
GRANT USAGE ON SCHEMA jis_ext,jis_audit_test TO jis_audit_reader;
ALTER TABLE jis_audit_test.clean ENABLE ROW LEVEL SECURITY;
CREATE POLICY visible_rows ON jis_audit_test.clean TO jis_audit_reader USING (visible);
SET ROLE jis_audit_reader;
DO $$
BEGIN
  BEGIN PERFORM jis_ext.audit_map_table('jis_audit_test.clean','s','t');
    RAISE EXCEPTION 'audit without SELECT privilege succeeded';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;
GRANT SELECT(s,t) ON jis_audit_test.clean TO jis_audit_reader;
SET ROLE jis_audit_reader;
DO $$
DECLARE actual text[];
BEGIN
  IF NOT row_security_active('jis_audit_test.clean') THEN RAISE EXCEPTION 'RLS test not active'; END IF;
  SELECT array_agg(source_key || '=' || replacement ORDER BY source_key COLLATE "C") INTO actual
    FROM jis_ext.prepare_map_rows('jis_audit_test.clean','s','t');
  IF actual IS DISTINCT FROM ARRAY['a=b','b=c','z=']::text[] OR
     NOT (SELECT usable FROM jis_ext.audit_map_table('jis_audit_test.clean','s','t',0))
  THEN RAISE EXCEPTION 'RLS or structuring failed: %',actual; END IF;
END $$;
RESET ROLE;
ROLLBACK;

BEGIN;
CREATE TEMP TABLE audit_trie_budget (key text);
INSERT INTO audit_trie_budget SELECT lpad(i::text,5,'0') || repeat('x',251)
  FROM generate_series(1,1100) AS s(i);
DO $$
BEGIN
  IF NOT EXISTS (SELECT FROM jis_ext.audit_charset_table('audit_trie_budget','key')
                 WHERE issue='charset_trie_limit' AND occurrence_count > 0 AND NOT usable)
     OR NOT EXISTS (SELECT FROM jis_ext.audit_charset_table('audit_trie_budget','key',0)
                 WHERE issue='summary' AND issue_groups=1 AND NOT usable)
  THEN RAISE EXCEPTION 'missing charset trie budget finding'; END IF;
  BEGIN
    PERFORM * FROM jis_ext.prepare_charset_rows('audit_trie_budget','key');
    RAISE EXCEPTION 'preparation accepted a charset over the trie budget';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
END $$;
ROLLBACK;
