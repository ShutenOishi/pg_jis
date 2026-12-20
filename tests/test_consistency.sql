BEGIN;
DO $$
DECLARE wrong integer;
BEGIN
  WITH examples(value) AS (VALUES (''),('日本😀語'),('Aｶﾞ'),(U&'か\309A😀'),
       ('葛' || chr(917760)),('𠮟'),('Ⅳ'),('ｶﾞA日本語'),(repeat('A',8192) || '日😀')),
       targets(profile) AS (VALUES ('0208'),('0208_nonkanji'),('0208_level1'),('0208_level2'),
                                   ('0213'),('0213_plane1'),('0213_plane2'),('cp932'))
  SELECT count(*) INTO wrong
  FROM examples,targets,(VALUES(true),(false)) settings(allow_ascii)
  WHERE jis_ext.is_valid(value,profile,allow_ascii) <> (jis_ext.invalid_count(value,profile,allow_ascii)=0)
     OR jis_ext.is_valid(value,profile,allow_ascii) <> (jis_ext.first_invalid(value,profile,allow_ascii)=0)
     OR jis_ext.is_valid(value,profile,allow_ascii) <> (jis_ext.keep_chars(value,profile,allow_ascii)=value)
     OR jis_ext.is_valid(value,profile,allow_ascii) <> (jis_ext.drop_chars(value,profile,allow_ascii)='')
     OR jis_ext.invalid_count(value,profile,allow_ascii) <>
        (SELECT count(*) FROM jis_ext.scan(value,profile,allow_ascii,true,2147483647));
  IF wrong <> 0 THEN RAISE EXCEPTION 'repertoire APIs disagree on % cases', wrong; END IF;
END $$;
CREATE TEMP TABLE consistency_map (src text, dst text);
INSERT INTO consistency_map VALUES ('a','b'),('b','c'),('X','Y'),('✨','');
DO $$
BEGIN
    IF EXISTS (
      SELECT FROM (VALUES(''),('c'),('abX'),('✨'),('日本a'),(repeat('a',8192))) AS e(s)
      WHERE jis_ext.replace_from_table(s,'consistency_map','src','dst') IS DISTINCT FROM
            jis_ext.replace_from_table(s,'consistency_map','src','dst',chain=>false)
    ) THEN RAISE EXCEPTION 'explicit chain=false changed default semantics'; END IF;
    IF jis_ext.replace_from_table('aX','consistency_map','src','dst',chain=>true) <> 'cY'
      OR NOT EXISTS (SELECT FROM jis_ext.audit_map_table('consistency_map','src','dst')
                     WHERE issue='summary' AND usable)
    THEN RAISE EXCEPTION 'chain and healthy audit disagree'; END IF;
END $$;
INSERT INTO consistency_map VALUES ('unused','unused'),('Z','W'),('W','Z');
DO $$
DECLARE reason text;
BEGIN
    IF NOT EXISTS (SELECT FROM jis_ext.audit_map_table('consistency_map','src','dst')
                   WHERE issue='self_cycle' AND source_key='unused' AND NOT usable)
       OR (SELECT count(*) FROM jis_ext.audit_map_table('consistency_map','src','dst')
           WHERE issue='cycle') <> 2
    THEN RAISE EXCEPTION 'audit did not report the expected visible cycle members'; END IF;
    BEGIN
        PERFORM jis_ext.replace_from_table('a','consistency_map','src','dst',chain=>true);
        RAISE EXCEPTION 'chain accepted audited cycles';
    EXCEPTION WHEN invalid_parameter_value THEN
        GET STACKED DIAGNOSTICS reason = MESSAGE_TEXT;
        IF strpos(reason, 'cycle')=0 THEN RAISE; END IF;
    END;
    IF jis_ext.replace_from_table('a','consistency_map','src','dst',chain=>false) <> 'b'
    THEN RAISE EXCEPTION 'audit/chain altered ordinary replacement'; END IF;
END $$;
ROLLBACK;

BEGIN;
CREATE TEMP TABLE charset_byte_budget (token text);
INSERT INTO charset_byte_budget SELECT repeat('a',256) FROM generate_series(1,32769);
DO $$
BEGIN
  BEGIN
    PERFORM jis_ext.is_in_charset('a','charset_byte_budget','token');
    RAISE EXCEPTION 'matcher accepted data over shared charset payload limit';
  EXCEPTION WHEN program_limit_exceeded THEN NULL; END;
  BEGIN
    PERFORM * FROM jis_ext.audit_charset_table('charset_byte_budget','token',0);
    RAISE EXCEPTION 'audit accepted data over shared charset payload limit';
  EXCEPTION WHEN program_limit_exceeded THEN NULL; END;
END $$;
ROLLBACK;

BEGIN;
CREATE TEMP TABLE levelmap(src text, dst text);
INSERT INTO levelmap VALUES ('①','壱'),('壱','一');
DO $$
DECLARE pair text := U&'か\309A';
BEGIN
  IF jis_ext.keep_chars(value => 'あ亜弌', target => '0208_level1') IS DISTINCT FROM '亜'
     OR jis_ext.drop_chars(target => '0208_level2', value => 'あ亜弌') IS DISTINCT FROM 'あ亜'
     OR jis_ext.keep_chars('Aあ亜弌','0208_nonkanji',allow_ascii => true) IS DISTINCT FROM 'Aあ'
     OR jis_ext.keep_chars(pair || '𠮟', '0213_plane1') IS DISTINCT FROM pair || '𠮟'
     OR NOT EXISTS (SELECT FROM jis_ext.scan(pair, '0213_plane2') WHERE NOT valid
                    AND repertoire_mask=4 AND unit=pair AND scalar_count=2)
     OR NOT EXISTS (SELECT FROM jis_ext.audit_summary(inputs=>ARRAY['亜','弌'],
                    target=>'0208_level1',example_limit=>1) WHERE example_indexes = ARRAY[2])
     OR NOT jis_ext.is_in_charset(value=>'①',charset_table=>'levelmap',token_column=>'src')
     OR jis_ext.degrade_from_table('①', 'levelmap','src','dst','0208_level1',chain=>true)
        IS DISTINCT FROM '一'
  THEN RAISE EXCEPTION 'subset profiles / named option consistency failed'; END IF;
END $$;
ROLLBACK;
