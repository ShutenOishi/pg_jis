BEGIN;
CREATE TEMP TABLE chain_test (src text, dst text);
INSERT INTO chain_test VALUES ('髙','😀'), ('😀','高'), ('日本','日'), ('日','本'), ('刪',''), ('境','x'), ('xa','消');
DO $$
BEGIN
    IF jis_ext.replace_from_table('髙日本刪境a', 'chain_test', 'src','dst') <> '😀日xa'
        OR jis_ext.replace_from_table('髙日本刪境a', 'chain_test', 'src','dst', false) <> '😀日xa'
        OR jis_ext.replace_from_table('髙日本刪境a', 'chain_test', 'src','dst', true) <> '高本xa'
        OR jis_ext.replace_from_table('髙日本刪境a', 'chain_test', 'src','dst', NULL) IS NOT NULL THEN
        RAISE EXCEPTION 'replacement did not honor single-pass, chaining, STRICT, or token boundaries';
    END IF;
    IF jis_ext.degrade_from_table('髙日本刪', 'chain_test', 'src','dst','0208',true,true) <> '高本' THEN
        RAISE EXCEPTION 'terminal range validation or intermediate out-of-range handling failed';
    END IF;
    BEGIN
        PERFORM jis_ext.degrade_from_table('髙日本刪', 'chain_test', 'src','dst','0208',true);
        RAISE EXCEPTION 'single-pass degradation did not reject an invalid intermediate';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
    BEGIN
        PERFORM jis_ext.degrade_from_table('髙日本刪', 'chain_test', 'src','dst','0208',false,true);
        RAISE EXCEPTION 'terminal validation did not reject ASCII outside strict 0208';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
END $$;
INSERT INTO chain_test VALUES ('未使用','未使用');
DO $$
BEGIN
    BEGIN
        PERFORM jis_ext.replace_from_table('高', 'chain_test', 'src','dst',true);
        RAISE EXCEPTION 'self cycle (unused by input) was not rejected';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
END $$;
DELETE FROM chain_test WHERE src = '未使用';
INSERT INTO chain_test VALUES ('未使用','未使用2'), ('未使用2','未使用');
DO $$
BEGIN
    BEGIN
        PERFORM jis_ext.replace_from_table('高', 'chain_test', 'src','dst',true);
        RAISE EXCEPTION 'mutual cycle (unused by input) was not rejected';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
END $$;
TRUNCATE chain_test;
INSERT INTO chain_test SELECT i::text, (i+1)::text FROM generate_series(1,10000) AS i;
DO $$
BEGIN
    IF jis_ext.replace_from_table('1,9999', 'chain_test', 'src','dst',true) <> '10001,10001' THEN
        RAISE EXCEPTION 'long chain did not reach the terminal';
    END IF;
END $$;
TRUNCATE chain_test;
INSERT INTO chain_test VALUES ('a',repeat('b',4096));
DO $$
BEGIN
    BEGIN
        PERFORM jis_ext.replace_from_table(repeat('a',8193), 'chain_test', 'src','dst',true);
        RAISE EXCEPTION 'growing output exceeded the resource limit';
    EXCEPTION WHEN program_limit_exceeded THEN NULL;
    END;
END $$;
ROLLBACK;
SELECT 'table-chain regression passed' AS result;

BEGIN;
CREATE TEMP TABLE multiscalar_map (src text, dst text);
INSERT INTO multiscalar_map VALUES
   ('葛','基底'), (U&'葛\+0E0100',U&'崎\FE00'), (U&'崎\FE00','東京'),
   (U&'か\3099',U&'か\309A'), ('日本語','かな'), ('日本','にほん'),
   (U&'葛\+0E0100',U&'崎\FE00');
DO $$
DECLARE first_input text := U&'葛\+0E0100/日本語/か\3099/が';
BEGIN
  IF convert_to(jis_ext.replace_from_table(first_input,'multiscalar_map','src','dst'),'UTF8')
     <> convert_to(U&'崎\FE00/かな/か\309A/が','UTF8')
     OR convert_to(jis_ext.replace_from_table(first_input,'multiscalar_map','src','dst',true),'UTF8')
     <> convert_to(U&'東京/かな/か\309A/が','UTF8')
     OR convert_to(jis_ext.replace_from_table(U&'葛\+0E0101','multiscalar_map','src','dst'),'UTF8')
     <> convert_to(U&'基底\+0E0101','UTF8') THEN
    RAISE EXCEPTION 'multi-scalar longest match, exact chain, raw match or unmatched selector changed';
  END IF;
  IF NOT EXISTS (SELECT FROM jis_ext.audit_map_table('multiscalar_map','src','dst',0)
                 WHERE issue='summary' AND usable AND issue_groups=1)
     OR (SELECT count(*) FROM jis_ext.prepare_map_rows('multiscalar_map','src','dst')) <> 6
     OR NOT EXISTS (SELECT FROM jis_ext.prepare_map_rows('multiscalar_map','src','dst')
                    WHERE convert_to(source_key,'UTF8')=convert_to(U&'葛\+0E0100','UTF8')
                      AND convert_to(replacement,'UTF8')=convert_to(U&'崎\FE00','UTF8')) THEN
    RAISE EXCEPTION 'audit or prepare changed multi-scalar rules';
  END IF;
END $$;
TRUNCATE multiscalar_map;
INSERT INTO multiscalar_map VALUES (U&'葛\+0E0100',U&'崎\FE00'),(U&'崎\FE00','東京');
DO $$
BEGIN
  IF jis_ext.degrade_from_table(U&'葛\+0E0100','multiscalar_map','src','dst','0208',false,true)
     IS DISTINCT FROM '東京' THEN RAISE EXCEPTION 'IVS to multi-character chained degradation failed'; END IF;
  BEGIN
    PERFORM jis_ext.degrade_from_table(U&'葛\+0E0100','multiscalar_map','src','dst','0208',false);
    RAISE EXCEPTION 'single-pass degradation accepted an out-of-range variation selector';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
END $$;
TRUNCATE multiscalar_map;
INSERT INTO multiscalar_map VALUES ('東京',U&'か\309A');
DO $$
BEGIN
  IF convert_to(jis_ext.degrade_from_table('東京','multiscalar_map','src','dst','0213',false),'UTF8')
     IS DISTINCT FROM convert_to(U&'か\309A','UTF8') THEN
    RAISE EXCEPTION 'single-pass degradation did not preserve a registered 0213 pair';
  END IF;
END $$;
TRUNCATE multiscalar_map;
INSERT INTO multiscalar_map VALUES (repeat('日',85)||'a',repeat('本',1365)||'b');
DO $$
BEGIN
  IF jis_ext.replace_from_table(repeat('日',85)||'a','multiscalar_map','src','dst')
      IS DISTINCT FROM repeat('本',1365)||'b' THEN
    RAISE EXCEPTION 'exact key and value byte limits were not accepted';
  END IF;
  INSERT INTO multiscalar_map VALUES (repeat('日',86),'本');
  IF NOT EXISTS (SELECT FROM jis_ext.audit_map_table('multiscalar_map','src','dst')
                 WHERE issue='oversize_key' AND NOT usable) THEN
    RAISE EXCEPTION 'multi-byte key limit was not enforced in bytes';
  END IF;
END $$;
ROLLBACK;
SELECT 'multi-scalar table-map regression passed' AS result;

BEGIN;
CREATE TEMP TABLE size_map(src text, dst text);
DO $$
DECLARE lim integer := 32 * 1024 * 1024;
BEGIN
  IF octet_length(jis_ext.replace_from_table(repeat('a',lim),'size_map','src','dst',chain=>true)) <> lim
     THEN RAISE EXCEPTION 'exact output cap rejected'; END IF;
  BEGIN
    PERFORM jis_ext.replace_from_table(repeat('a',lim+1),'size_map','src','dst',chain=>true);
    RAISE EXCEPTION 'empty map: expected a chain output size error';
  EXCEPTION WHEN program_limit_exceeded THEN NULL; END;
  INSERT INTO size_map VALUES ('b','');
  BEGIN
    PERFORM jis_ext.degrade_from_table(repeat('a',lim+1),'size_map','src','dst','cp932',chain=>true);
    RAISE EXCEPTION 'unmatched map: expected a chain output size error';
  EXCEPTION WHEN program_limit_exceeded THEN NULL; END;
  IF octet_length(jis_ext.replace_from_table(repeat('a',lim)||'b','size_map','src','dst',chain=>true)) <> lim
     THEN RAISE EXCEPTION 'input may be bigger than the cap if the result fits'; END IF;
END $$;
ROLLBACK;
