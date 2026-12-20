BEGIN;
CREATE TEMP TABLE audit_degrade_sample (src text, dst text);
INSERT INTO audit_degrade_sample VALUES
  ('旧字','通称😀'), ('通称😀','漢'), ('異体','A😀'), ('略字','異体'), ('削除','');
DO $$
DECLARE r record;
BEGIN
  SELECT * INTO r FROM jis_ext.audit_degrade_table('audit_degrade_sample','src','dst','0208',allow_ascii=>true)
  WHERE source_key='旧字';
  IF (r.issue,r.replacement,r.first_invalid_scalar_position)
        IS DISTINCT FROM ('out_of_range'::text,'通称😀'::text,3)
  THEN RAISE EXCEPTION 'wrong immediate destination finding: %',r; END IF;

  SELECT * INTO r FROM jis_ext.audit_degrade_table('audit_degrade_sample','src','dst','0208',allow_ascii=>true,chain=>true)
  WHERE source_key='略字';
  IF (r.issue,r.replacement,r.first_invalid_scalar_position)
        IS DISTINCT FROM ('out_of_range'::text,'A😀'::text,2)
  THEN RAISE EXCEPTION 'wrong chained destination finding: %',r; END IF;
  IF EXISTS (SELECT FROM jis_ext.audit_degrade_table('audit_degrade_sample','src','dst','0208',chain=>true)
             WHERE source_key IN ('旧字','削除'))
  THEN RAISE EXCEPTION 'valid terminal or deletion reported'; END IF;

  SELECT * INTO STRICT r FROM jis_ext.audit_degrade_table('audit_degrade_sample','src','dst','0208',
                          allow_ascii=>true,chain=>true,example_limit=>0);
  IF (r.issue,r.usable,r.issue_groups) IS DISTINCT FROM ('summary'::text,false,2)
     OR r.first_invalid_scalar_position IS NOT NULL
  THEN RAISE EXCEPTION 'capped examples affected summary: %',r; END IF;
END $$;

CREATE TEMP TABLE audit_degrade_cycles (src text, dst text);
INSERT INTO audit_degrade_cycles VALUES
  ('甲','乙'), ('乙','甲'), ('前','甲'), ('異','葛'), ('異','崎'), ('後','異');
DO $$
BEGIN
  IF (SELECT count(*) FROM jis_ext.audit_degrade_table('audit_degrade_cycles','src','dst','0208')
      WHERE issue='cycle') <> 0
     OR (SELECT count(*) FROM jis_ext.audit_degrade_table('audit_degrade_cycles','src','dst','0208',chain=>true)
        WHERE issue='cycle') <> 2
     OR EXISTS (SELECT FROM jis_ext.audit_degrade_table('audit_degrade_cycles','src','dst','0208',chain=>true)
                WHERE source_key IN ('前','後'))
  THEN RAISE EXCEPTION 'chain cycles or indeterminate terminals reported incorrectly'; END IF;
END $$;

CREATE ROLE jis_audit_degrade_reader;
GRANT USAGE ON SCHEMA jis_ext TO jis_audit_degrade_reader;
CREATE TABLE audit_degrade_rls (src text, dst text, visible boolean);
INSERT INTO audit_degrade_rls VALUES ('甲','😀',false),('乙','漢',true);
ALTER TABLE audit_degrade_rls ENABLE ROW LEVEL SECURITY;
CREATE POLICY visible_only ON audit_degrade_rls TO jis_audit_degrade_reader USING (visible);
GRANT SELECT (src,dst) ON audit_degrade_rls TO jis_audit_degrade_reader;
SET ROLE jis_audit_degrade_reader;
DO $$
BEGIN
  IF NOT (SELECT usable FROM jis_ext.audit_degrade_table('audit_degrade_rls','src','dst','0208')
          WHERE issue='summary')
  THEN RAISE EXCEPTION 'filtered row leaked into audit'; END IF;
END $$;
RESET ROLE;
ROLLBACK;
