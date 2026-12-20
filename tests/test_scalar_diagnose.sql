DO $$
DECLARE
  r record; t text; g text; a bool; z int; u int; b int;
BEGIN
  FOREACH t IN ARRAY ARRAY['','ABCDEFGH',repeat('X',33)||'😀',U&'か\309A😀',U&'葛\+0E0100','ｶﾞ漢字','!!日本😀😀!'] LOOP
    FOREACH g IN ARRAY ARRAY['0208','0213','cp932','0208_level1','0213_plane2'] LOOP
      FOREACH a IN ARRAY ARRAY[true,false] LOOP
        SELECT count(*)::int,min(scalar_position),min(utf8_byte_position) INTO z,u,b
          FROM jis_ext.scan(t,g,a,true,1000);
        SELECT * INTO r FROM jis_ext.diagnose(t,g,a);
        IF ROW(r.ok,r.invalid_count,r.first_invalid_scalar_position,r.first_invalid_utf8_byte_position)
           IS DISTINCT FROM ROW(z=0,z,u,b) OR jis_ext.invalid_count(t,g,a) <> z
        THEN RAISE EXCEPTION 'scan disagreement: %,%,%,%',t,g,a,r; END IF;
      END LOOP;
    END LOOP;
  END LOOP;
  SELECT * INTO r FROM jis_ext.preview_replace_from_json('日😀','0208','{"😀":""}');
  IF r.status <> 'mapped' OR r.replacement IS DISTINCT FROM '' OR r.scalar_position <> 2 THEN RAISE EXCEPTION '%',r; END IF;
  BEGIN PERFORM * FROM jis_ext.preview_replace_from_json('日','0208','{"😀":null}',false,0);
    RAISE EXCEPTION 'JSON null accepted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
END $$;
