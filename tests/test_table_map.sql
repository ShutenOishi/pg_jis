BEGIN;

CREATE SCHEMA jis_map_test;

CREATE TABLE jis_map_test."map;name" ("source""key" text, "target';value" varchar);

INSERT INTO jis_map_test."map;name" VALUES
    ('高','髙'), ('髙','高'), ('日本','日'), ('日','X'), ('😀',''), ('日󠄀','本'), ('高','髙');

DO $$
DECLARE mapping regclass := 'jis_map_test."map;name"';
BEGIN
    IF jis_ext.replace_from_table('高髙日本日😀日󠄀Α', mapping, 'source"key', 'target'';value') <> '髙高日X本Α'
       OR jis_ext.replace_from_table('', mapping, 'source"key', 'target'';value') <> ''
       OR jis_ext.replace_from_table(NULL, mapping, 'source"key', 'target'';value') IS NOT NULL THEN
        RAISE EXCEPTION 'pinned longest matching, deletion, or STRICT failed';
    END IF;
    IF (SELECT count(*) FROM jis_map_test."map;name") <> 7 THEN
        RAISE EXCEPTION 'mapping table was modified';
    END IF;
    BEGIN
        PERFORM jis_ext.degrade_from_table('日', mapping, 'source"key', 'target'';value','0208');
        RAISE EXCEPTION 'bad destination accepted';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
    BEGIN
        PERFORM jis_ext.replace_from_table('日', mapping, 'unknown', 'target'';value');
        RAISE EXCEPTION 'missing column accepted';
    EXCEPTION WHEN undefined_column THEN NULL;
    END;
END $$;

CREATE TABLE jis_map_test.degradation (src text, dst text);

INSERT INTO jis_map_test.degradation VALUES ('髙','高'), ('高','日'), ('日','本'), ('😀','');

DO $$
BEGIN
    IF jis_ext.degrade_from_table('髙高日😀?', 'jis_map_test.degradation','src','dst','0208') <> '高日本?' THEN
        RAISE EXCEPTION 'noncascading strict destination conversion failed';
    END IF;
END $$;

CREATE TABLE jis_map_test.invalid (src text, dst text);

INSERT INTO jis_map_test.invalid VALUES ('a','x'), ('a','y');

DO $$
BEGIN
    BEGIN
        PERFORM jis_ext.replace_from_table('a','jis_map_test.invalid','src','dst');
        RAISE EXCEPTION 'conflicting key accepted';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
    TRUNCATE jis_map_test.invalid;
    INSERT INTO jis_map_test.invalid VALUES ('','x');
    BEGIN
        PERFORM jis_ext.replace_from_table('a','jis_map_test.invalid','src','dst');
        RAISE EXCEPTION 'empty key accepted';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
    TRUNCATE jis_map_test.invalid;
    INSERT INTO jis_map_test.invalid VALUES ('a',NULL);
    BEGIN
        PERFORM jis_ext.replace_from_table('a','jis_map_test.invalid','src','dst');
        RAISE EXCEPTION 'NULL value accepted';
    EXCEPTION WHEN null_value_not_allowed THEN NULL;
    END;
    TRUNCATE jis_map_test.invalid;
    INSERT INTO jis_map_test.invalid VALUES ('a',repeat('x',100000));
    BEGIN
        PERFORM jis_ext.replace_from_table('a','jis_map_test.invalid','src','dst');
        RAISE EXCEPTION 'oversized value accepted';
    EXCEPTION WHEN program_limit_exceeded THEN NULL;
    END;
END $$;

CREATE ROLE jis_map_test_reader NOLOGIN;

GRANT USAGE ON SCHEMA jis_map_test, jis_ext TO jis_map_test_reader;

GRANT SELECT (src) ON jis_map_test.degradation TO jis_map_test_reader;

SET LOCAL ROLE jis_map_test_reader;

DO $$
BEGIN
    BEGIN
        PERFORM jis_ext.replace_from_table('髙','jis_map_test.degradation','src','dst');
        RAISE EXCEPTION 'missing destination column SELECT privilege was bypassed';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END $$;

RESET ROLE;

GRANT SELECT (dst) ON jis_map_test.degradation TO jis_map_test_reader;

ALTER TABLE jis_map_test.degradation ENABLE ROW LEVEL SECURITY;

CREATE POLICY selected_rules ON jis_map_test.degradation FOR SELECT TO jis_map_test_reader USING (src = '髙');

SET LOCAL ROLE jis_map_test_reader;

DO $$
BEGIN
    IF (SELECT count(src) FROM jis_map_test.degradation) <> 1 THEN
        RAISE EXCEPTION 'direct table RLS baseline failed';
    END IF;
    IF jis_ext.replace_from_table('髙高日','jis_map_test.degradation','src','dst') <> '高高日' THEN
        RAISE EXCEPTION 'mapping did not honor RLS';
    END IF;
END $$;

RESET ROLE;

ROLLBACK;

SELECT 'table-map regression passed' AS result;
