BEGIN;
CREATE SCHEMA jis_preview_test;
CREATE TABLE jis_preview_test.rules(src text,dst text);
INSERT INTO jis_preview_test.rules VALUES ('日󠄀','髙'),('髙','高'),('😀','');
DO $$
BEGIN
 IF (SELECT array_agg(ROW(scalar_position,utf8_byte_position,source,replacement)::text ORDER BY scalar_position)
       FROM jis_ext.preview_replace_from_table('A日󠄀😀', 'jis_preview_test.rules','src','dst',chain=>true))
      IS DISTINCT FROM ARRAY['(2,2,日󠄀,高)','(4,9,😀,"")']
 OR jis_ext.replace_from_table('A日󠄀😀','jis_preview_test.rules','src','dst',true) <> 'A高'
 OR (SELECT count(*) FROM jis_ext.preview_replace_from_table('A日󠄀😀','jis_preview_test.rules','src','dst',1,true)) <> 1
 OR (SELECT count(*) FROM jis_ext.preview_replace_from_table(NULL,'jis_preview_test.rules','src','dst')) <> 0 THEN
  RAISE EXCEPTION 'preview mismatch';
 END IF;
END $$;
-- The 32 MiB preview limit counts uncompressed UTF-8 payload bytes.
-- One early match keeps each accepted input from being scanned in full.
CREATE TABLE jis_preview_test.preview_limits(n integer, payload text);
INSERT INTO jis_preview_test.preview_limits
 SELECT n, '😀' || repeat('x', n - octet_length('😀'::text))
 FROM generate_series(33554431, 33554433) AS g(n);
DO $$
DECLARE
 r record;
BEGIN
 FOR r IN SELECT n, payload FROM jis_preview_test.preview_limits ORDER BY n LOOP
  IF octet_length(r.payload) <> r.n THEN
   RAISE EXCEPTION 'invalid preview boundary fixture';
  END IF;
  IF r.n <= 33554432 THEN
   IF (SELECT count(*) FROM jis_ext.preview_replace_from_table(
        r.payload, 'jis_preview_test.rules', 'src', 'dst', max_matches=>1)) <> 1
   OR (SELECT count(*) FROM jis_ext.preview_degrade_from_table(
        r.payload, 'jis_preview_test.rules', 'src', 'dst', 'cp932', max_matches=>1)) <> 1 THEN
    RAISE EXCEPTION 'preview boundary not accepted: % bytes', r.n;
   END IF;
  ELSE
   BEGIN
    PERFORM * FROM jis_ext.preview_replace_from_table(
        r.payload, 'jis_preview_test.rules', 'src', 'dst', max_matches=>1);
    RAISE EXCEPTION 'oversized replacement preview accepted';
   EXCEPTION WHEN SQLSTATE '54000' THEN NULL;
   END;
   BEGIN
    PERFORM * FROM jis_ext.preview_degrade_from_table(
        r.payload, 'jis_preview_test.rules', 'src', 'dst', 'cp932', max_matches=>1);
    RAISE EXCEPTION 'oversized degradation preview accepted';
   EXCEPTION WHEN SQLSTATE '54000' THEN NULL;
   END;
  END IF;
 END LOOP;
END $$;
CREATE ROLE jis_preview_reader NOLOGIN;
GRANT USAGE ON SCHEMA jis_preview_test,jis_ext TO jis_preview_reader;
GRANT SELECT (src) ON jis_preview_test.rules TO jis_preview_reader;
SET LOCAL ROLE jis_preview_reader;
DO $$
BEGIN
 BEGIN
  PERFORM * FROM jis_ext.preview_replace_from_table('髙','jis_preview_test.rules','src','dst',0);
  RAISE EXCEPTION 'ACL bypass';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
END $$;
RESET ROLE;
GRANT SELECT (dst) ON jis_preview_test.rules TO jis_preview_reader;
ALTER TABLE jis_preview_test.rules ENABLE ROW LEVEL SECURITY;
CREATE POLICY preview_visible ON jis_preview_test.rules FOR SELECT TO jis_preview_reader USING (src = '髙');
SET LOCAL ROLE jis_preview_reader;
DO $$
BEGIN
 IF (SELECT count(*) FROM jis_ext.preview_replace_from_table('日󠄀髙','jis_preview_test.rules','src','dst')) <> 1 THEN
  RAISE EXCEPTION 'RLS mismatch';
 END IF;
END $$;
RESET ROLE;
INSERT INTO jis_preview_test.rules VALUES ('高','髙');
DO $$
BEGIN
 BEGIN
  PERFORM * FROM jis_ext.preview_replace_from_table('A','jis_preview_test.rules','src','dst',0,true);
  RAISE EXCEPTION 'cycle accepted';
 EXCEPTION WHEN invalid_parameter_value THEN NULL;
 END;
END $$;
ROLLBACK;
SELECT 'preview regression passed';
