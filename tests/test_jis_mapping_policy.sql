-- Check the specified JIS Unicode choices independently of the host iconv profile.
-- For the three differing positions, include the chosen and alternative values.
DO $$
DECLARE
    c record;
    s text;
BEGIN
    FOR c IN
        SELECT * FROM (VALUES
            (x'2014'::int, 0),
            (x'2015'::int, 5),
            (x'2985'::int, 4),
            (x'2986'::int, 4),
            (x'FF5F'::int, 0),
            (x'FF60'::int, 0)
        ) AS expected(codepoint, jis_mask)
    LOOP
        s := pg_catalog.chr(c.codepoint);
        IF (jis_ext.unit_mask(s) & 31) IS DISTINCT FROM c.jis_mask
           OR jis_ext.is_0208(s) IS DISTINCT FROM ((c.jis_mask & 19) <> 0)
           OR jis_ext.is_valid(s, '0208_nonkanji') IS DISTINCT FROM ((c.jis_mask & 1) <> 0)
           OR jis_ext.is_0213(s) IS DISTINCT FROM ((c.jis_mask & 12) <> 0)
           OR jis_ext.is_valid(s, '0213_plane1') IS DISTINCT FROM ((c.jis_mask & 4) <> 0)
           OR jis_ext.is_valid(s, '0213_plane2') IS DISTINCT FROM ((c.jis_mask & 8) <> 0)
        THEN
            RAISE EXCEPTION 'JIS Unicode mapping changed for U+%, expected mask %',
                pg_catalog.upper(pg_catalog.to_hex(c.codepoint)), c.jis_mask;
        END IF;
    END LOOP;
END $$;
