DO $$
DECLARE v bytea; widths integer[];
BEGIN
    IF jis_ext.is_valid_cp932_record('\x41fa4a93fa', '[0:3]={0,1,2,2}')
           IS DISTINCT FROM true
       OR jis_ext.is_valid_cp932_record('','{}') IS DISTINCT FROM true
       OR jis_ext.is_valid_cp932_record('',ARRAY[0,0]) IS DISTINCT FROM true
       OR jis_ext.is_valid_cp932_record('\x41fa4a93fa', ARRAY[2,1,2])
           IS DISTINCT FROM false
       OR jis_ext.is_valid_cp932_record('\x00', ARRAY[1]) IS DISTINCT FROM false
       OR jis_ext.is_valid_cp932_record('\x41', ARRAY[2]) IS DISTINCT FROM false
       OR jis_ext.is_valid_cp932_record('\x4142', ARRAY[1]) IS DISTINCT FROM false
       OR jis_ext.is_valid_cp932_record(NULL, ARRAY[0]) IS NOT NULL
       OR jis_ext.is_valid_cp932_record('', NULL) IS NOT NULL
    THEN RAISE EXCEPTION 'fixed-width record validation mismatch'; END IF;

    FOR v IN SELECT convert_to(repeat('A',n),'UTF8')||'\x93fa00fa4a'::bytea
                 FROM generate_series(0,33) g(n)
             UNION ALL
             SELECT convert_to(repeat('A',n),'UTF8')||'\x93fafa4a'::bytea
                 FROM generate_series(0,33) g(n)
    LOOP
        FOR widths IN SELECT ARRAY[i,0,octet_length(v)-i]
                      FROM generate_series(0,octet_length(v)) g(i)
        LOOP
            IF jis_ext.is_valid_cp932_record(v,widths)
                 IS DISTINCT FROM ((jis_ext.diagnose_cp932_record(v,widths)).status = 'ok')
            THEN RAISE EXCEPTION 'predicate and diagnosis disagree for layout %',widths; END IF;
        END LOOP;
    END LOOP;

    BEGIN PERFORM jis_ext.is_valid_cp932_record('',ARRAY[NULL::int]); RAISE EXCEPTION 'NULL width accepted';
    EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
    BEGIN PERFORM jis_ext.is_valid_cp932_record('',ARRAY[-1]); RAISE EXCEPTION 'negative width accepted';
    EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
    BEGIN PERFORM jis_ext.is_valid_cp932_record('',ARRAY[[0]]); RAISE EXCEPTION 'multidimensional width accepted';
    EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
END $$;
-- The exact ceilings are usable; one beyond either ceiling is SQLSTATE 54000.
-- Invalid layout parameters are 22023, not false.
DO $$
DECLARE
    max_bytes constant integer := 33554432;
    max_fields constant integer := 10000;
    cap bytea := convert_to(repeat('A',max_bytes),'UTF8');
BEGIN
    IF jis_ext.is_valid_cp932_record(cap,ARRAY[max_bytes - 1,1])
           IS DISTINCT FROM true
       OR jis_ext.is_valid_cp932_record(cap,ARRAY[max_bytes - 1])
           IS DISTINCT FROM false
       OR jis_ext.is_valid_cp932_record('',array_fill(0,ARRAY[max_fields]))
           IS DISTINCT FROM true
       OR jis_ext.is_valid_cp932_record('\x8140','[-3:-1]={0,2,0}')
           IS DISTINCT FROM true
       OR jis_ext.is_valid_cp932_record('\x8140',ARRAY[1,1])
           IS DISTINCT FROM false
       OR jis_ext.is_valid_cp932_record('\x80',ARRAY[1]) IS DISTINCT FROM false
       OR jis_ext.is_valid_cp932_record('\x81ff',ARRAY[2]) IS DISTINCT FROM false
       OR jis_ext.is_valid_cp932_record('\xfa4a',ARRAY[2]) IS DISTINCT FROM true
       OR jis_ext.is_canonical_cp932('\xfa4a') IS DISTINCT FROM false
    THEN RAISE EXCEPTION 'fixed-width record boundary/validity mismatch'; END IF;

    BEGIN PERFORM jis_ext.is_valid_cp932_record(cap || '\x41'::bytea,ARRAY[max_bytes]);
        RAISE EXCEPTION 'oversized input accepted';
    EXCEPTION WHEN SQLSTATE '54000' THEN NULL; END;
    BEGIN PERFORM jis_ext.is_valid_cp932_record('',ARRAY[max_bytes,1]);
        RAISE EXCEPTION 'oversized width sum accepted';
    EXCEPTION WHEN SQLSTATE '54000' THEN NULL; END;
    BEGIN PERFORM jis_ext.is_valid_cp932_record('',ARRAY['2147483647'::integer]);
        RAISE EXCEPTION 'maximum int32 width accepted';
    EXCEPTION WHEN SQLSTATE '54000' THEN NULL; END;
    BEGIN PERFORM jis_ext.is_valid_cp932_record('',ARRAY['-2147483648'::integer]);
        RAISE EXCEPTION 'minimum int32 width accepted';
    EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
    BEGIN PERFORM jis_ext.is_valid_cp932_record('',array_fill(0,ARRAY[max_fields+1]));
        RAISE EXCEPTION 'oversized number of fields accepted';
    EXCEPTION WHEN SQLSTATE '54000' THEN NULL; END;
END $$;
