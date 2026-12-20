BEGIN;
CREATE TEMP TABLE final_map(src text,dst text);
INSERT INTO final_map VALUES ('😀','😺'),('😺','日'),('X','');
DO $$
DECLARE r record; t text; a bool; expected text[]; msg text;
BEGIN
  FOREACH t IN ARRAY ARRAY['','AB','日','A日本','ｶﾞ','髙①',U&'か\309A',U&'\02E9\02E5\02E9','𠮟','日本😀','あ東京'] LOOP
    FOREACH a IN ARRAY ARRAY[false,true] LOOP
      SELECT coalesce(array_agg(p ORDER BY n),'{}') INTO expected
      FROM unnest(ARRAY['0208','0208_nonkanji','0208_level1','0208_level2','0213','0213_plane1','0213_plane2','cp932'])
           WITH ORDINALITY AS v(p,n) WHERE jis_ext.is_valid(t,p,a);
      IF jis_ext.matching_profiles(t,a) IS DISTINCT FROM expected THEN RAISE EXCEPTION 'profile disagreement: %',t; END IF;
    END LOOP;
  END LOOP;
  IF jis_ext.replace_invalid('😀日😺','0208','丸') IS DISTINCT FROM '丸日丸' OR
     jis_ext.replace_invalid('A😀日本','0208','',allow_ascii=>true) IS DISTINCT FROM 'A日本' OR
     jis_ext.replace_invalid(U&'か\309A😀','0213','丸') IS DISTINCT FROM U&'か\309A丸' OR
     jis_ext.replace_invalid(NULL,'0208','丸') IS NOT NULL THEN RAISE EXCEPTION 'explicit fallback'; END IF;
  BEGIN PERFORM jis_ext.replace_invalid('日','0208','😀'); RAISE EXCEPTION 'invalid fallback';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  SELECT * INTO r FROM jis_ext.rank_invalid_units('日本😺😀😀😺𠮟','0208',1);
  IF ROW(r.unit,r.occurrences,r.first_scalar_position,r.first_utf8_byte_position)
       IS DISTINCT FROM ROW('😺'::text,2,3,7) OR
     NOT EXISTS(SELECT FROM jis_ext.rank_invalid_units(U&'か\309Aか\309A','0213_plane2')
                     WHERE unit=U&'か\309A' AND occurrences=2) OR
     EXISTS(SELECT FROM jis_ext.rank_invalid_units('😀','0208',0))
  THEN RAISE EXCEPTION 'invalid units ranking %',r; END IF;
  IF jis_ext.degrade_from_table('😀X😺','final_map','src','dst','0208',chain=>true,require_valid=>true) <> '日日' OR
     jis_ext.degrade_from_table('😀🦊','final_map','src','dst','0208',chain=>true) <> '日🦊' OR
     jis_ext.degrade_batch_from_table('[-1:1]={😀,NULL,😺}','final_map','src','dst','0208',chain=>true,require_valid=>true)
       IS DISTINCT FROM '[-1:1]={日,NULL,日}'::text[]
  THEN RAISE EXCEPTION 'strict degradation did not retain valid values'; END IF;
  BEGIN PERFORM jis_ext.degrade_from_table('😀🦊','final_map','src','dst','0208',chain=>true,require_valid=>true);
    RAISE EXCEPTION 'unsupported output accepted';
  EXCEPTION WHEN invalid_parameter_value THEN GET STACKED DIAGNOSTICS msg=PG_EXCEPTION_DETAIL;
      IF msg <> 'Output scalar 2.' THEN RAISE EXCEPTION '%',msg; END IF;
  END;
  BEGIN PERFORM jis_ext.degrade_batch_from_table('[-1:0]={😀,🦊}','final_map','src','dst','0208',chain=>true,require_valid=>true);
    RAISE EXCEPTION 'unsupported batch output accepted';
  EXCEPTION WHEN invalid_parameter_value THEN GET STACKED DIAGNOSTICS msg=PG_EXCEPTION_DETAIL;
      IF msg <> 'Array index 0, output scalar 1.' THEN RAISE EXCEPTION '%',msg; END IF;
  END;
  IF (SELECT array_agg(replacement ORDER BY scalar_position)
      FROM jis_ext.preview_degrade_from_table('😀X','final_map','src','dst','0208',chain=>true))
      IS DISTINCT FROM ARRAY['日',''] THEN RAISE EXCEPTION 'wrong degradation preview'; END IF;
  BEGIN PERFORM * FROM jis_ext.preview_degrade_from_table('','final_map','src','dst','0208',max_matches=>0);
    RAISE EXCEPTION 'preview allowed unrepresentable destination';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
END $$;
ROLLBACK;
