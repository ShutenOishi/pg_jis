BEGIN;
DROP EXTENSION pg_jis;
SET LOCAL search_path = public, pg_catalog;
CREATE EXTENSION pg_jis;
DO $$
BEGIN
  IF (SELECT array_agg(version ORDER BY version) FROM pg_catalog.pg_available_extension_versions WHERE name='pg_jis')
       IS DISTINCT FROM ARRAY['1.0']::text[]
     OR NOT EXISTS (SELECT FROM pg_catalog.pg_extension WHERE extname='pg_jis' AND extversion='1.0'
                    AND extnamespace='jis_ext'::regnamespace AND NOT extrelocatable)
     OR NOT jis_ext.is_cp932('髙')
     OR pg_catalog.to_regprocedure('public.is_cp932(text)') IS NOT NULL
  THEN RAISE EXCEPTION 'single 1.0 or default schema check failed'; END IF;
END
$$;
DROP EXTENSION pg_jis;
DO $$
BEGIN
  BEGIN
    CREATE EXTENSION pg_jis WITH SCHEMA public;
    RAISE EXCEPTION 'public unexpectedly accepted';
  EXCEPTION WHEN feature_not_supported THEN NULL;
  END;
  BEGIN
    CREATE EXTENSION pg_jis VERSION '99.99.99';
    RAISE EXCEPTION 'unavailable extension version unexpectedly accepted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
END
$$;
ROLLBACK;
SELECT '1.0 default schema regression passed' AS result;
