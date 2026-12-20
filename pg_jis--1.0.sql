\echo Use "CREATE EXTENSION pg_jis" to load this file. \quit

-- Single installation script for pg_jis 1.0.

DO $install$
DECLARE
    target_schema pg_catalog.pg_namespace%ROWTYPE;
BEGIN
    IF pg_catalog.getdatabaseencoding() <> 'UTF8' THEN
        RAISE EXCEPTION 'pg_jis requires a UTF8 database'
          USING ERRCODE = 'feature_not_supported';
    END IF;

    SELECT n.* INTO STRICT target_schema
    FROM pg_catalog.pg_namespace AS n
    JOIN pg_catalog.pg_extension AS e ON e.extnamespace = n.oid
    WHERE e.extname = 'pg_jis';

    IF target_schema.nspname IN ('public', 'information_schema')
       OR pg_catalog.left(target_schema.nspname::pg_catalog.text, 3) = 'pg_'
    THEN
        RAISE EXCEPTION 'pg_jis installation requires a dedicated non-system schema'
          USING ERRCODE = 'invalid_schema_name';
    END IF;
    IF NOT EXISTS (
        SELECT FROM pg_catalog.pg_roles
        WHERE oid = target_schema.nspowner AND rolname = current_user AND rolsuper
    )
    OR EXISTS (
        SELECT FROM pg_catalog.aclexplode(
            coalesce(target_schema.nspacl, pg_catalog.acldefault('n', target_schema.nspowner))
        ) AS a
        WHERE a.privilege_type = 'CREATE' AND a.grantee <> target_schema.nspowner
    )
    THEN
        RAISE EXCEPTION 'pg_jis target schema must be owned by the installing superuser and grant CREATE to no other role'
          USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF EXISTS (
        SELECT FROM pg_catalog.pg_depend
        WHERE refclassid = 'pg_catalog.pg_namespace'::pg_catalog.regclass
          AND refobjid = target_schema.oid
          AND classid <> 'pg_catalog.pg_extension'::pg_catalog.regclass
    ) THEN
        RAISE EXCEPTION 'pg_jis installation requires an empty schema'
          USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
END
$install$;

CREATE FUNCTION is_valid(value text, target text, allow_ascii boolean DEFAULT false)
RETURNS boolean AS 'MODULE_PATHNAME', 'pg_jis_is'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION first_invalid(value text, target text, allow_ascii boolean DEFAULT false)
RETURNS integer AS 'MODULE_PATHNAME', 'pg_jis_first_invalid'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION diagnose(value text, target text, allow_ascii boolean DEFAULT false,
    OUT ok boolean, OUT invalid_count integer,
    OUT first_invalid_scalar_position integer, OUT first_invalid_utf8_byte_position integer)
RETURNS record AS 'MODULE_PATHNAME', 'pg_jis_diagnose'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION invalid_count(value text, target text, allow_ascii boolean DEFAULT false)
RETURNS integer AS 'MODULE_PATHNAME', 'pg_jis_invalid_count'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION unit_mask(unit text)
RETURNS integer AS 'MODULE_PATHNAME', 'pg_jis_mask'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION matching_profiles(value text, allow_ascii boolean DEFAULT false)
RETURNS text[] AS 'MODULE_PATHNAME', 'pg_jis_matching_profiles'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION rank_invalid_units(value text, target text, max_rows integer DEFAULT 100, allow_ascii boolean DEFAULT false)
RETURNS TABLE(unit text, occurrences integer, first_scalar_position integer, first_utf8_byte_position integer)
AS 'MODULE_PATHNAME', 'pg_jis_rank_invalid_units'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION replace_invalid(value text, target text, replacement text, allow_ascii boolean DEFAULT false)
RETURNS text AS 'MODULE_PATHNAME', 'pg_jis_replace_invalid'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION scan(value text, target text, allow_ascii boolean DEFAULT false,
                            only_invalid boolean DEFAULT true, max_rows integer DEFAULT 1000)
RETURNS TABLE (scalar_position integer, utf8_byte_position integer, unit text, scalar_count integer,
               repertoire_mask integer, valid boolean)
AS 'MODULE_PATHNAME', 'pg_jis_scan'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION is_0208(value text, allow_ascii boolean DEFAULT false)
RETURNS boolean LANGUAGE SQL IMMUTABLE STRICT PARALLEL SAFE
RETURN is_valid(value, '0208', allow_ascii);

CREATE FUNCTION is_0213(value text, allow_ascii boolean DEFAULT false)
RETURNS boolean LANGUAGE SQL IMMUTABLE STRICT PARALLEL SAFE
RETURN is_valid(value, '0213', allow_ascii);

CREATE FUNCTION is_cp932(value text)
RETURNS boolean LANGUAGE SQL IMMUTABLE STRICT PARALLEL SAFE
RETURN is_valid(value, 'cp932', true);

CREATE FUNCTION octet_length_cp932(value text)
RETURNS bigint AS 'MODULE_PATHNAME', 'pg_jis_cp932_octet_length'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION fits_cp932(value text, max_bytes bigint)
RETURNS boolean AS 'MODULE_PATHNAME', 'pg_jis_cp932_fits'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION audit(inputs text[], target text, allow_ascii boolean DEFAULT false)
RETURNS TABLE (input_index integer, valid boolean, invalid_count integer,
               first_invalid_scalar_position integer, first_invalid_utf8_byte_position integer)
AS 'MODULE_PATHNAME', 'pg_jis_audit'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION encode_cp932(value text)
RETURNS bytea AS 'MODULE_PATHNAME', 'pg_jis_cp932_encode'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION encode_cp932_fixed(value text, field_bytes bigint)
RETURNS bytea AS 'MODULE_PATHNAME', 'pg_jis_encode_cp932_fixed'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION decode_cp932(value bytea)
RETURNS text AS 'MODULE_PATHNAME', 'pg_jis_cp932_decode'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION decode_cp932_record(value bytea, field_widths integer[])
RETURNS text[] AS 'MODULE_PATHNAME', 'pg_jis_decode_cp932_record'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION encode_cp932_record(field_values text[], field_widths integer[])
RETURNS bytea AS 'MODULE_PATHNAME', 'pg_jis_encode_cp932_record'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION is_valid_cp932_record(value bytea, field_widths integer[])
RETURNS boolean AS 'MODULE_PATHNAME', 'pg_jis_is_valid_cp932_record'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION diagnose_cp932_record(value bytea, field_widths integer[],
    OUT status text, OUT field_index integer, OUT field_byte_position integer, OUT record_byte_position integer)
RETURNS record AS 'MODULE_PATHNAME', 'pg_jis_diagnose_cp932_record'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION is_canonical_cp932(value bytea)
RETURNS boolean AS 'MODULE_PATHNAME', 'pg_jis_is_canonical_cp932'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION fits_cp932_record(field_values text[], field_widths integer[])
RETURNS boolean AS 'MODULE_PATHNAME', 'pg_jis_fits_cp932_record'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION diagnose_cp932_fields(field_values text[], field_widths integer[])
RETURNS TABLE(field_index integer, status text, field_width integer, bytes_before integer,
              first_invalid_scalar_position integer, first_invalid_utf8_byte_position integer)
AS 'MODULE_PATHNAME', 'pg_jis_diagnose_cp932_fields'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION scan_cp932(value bytea, only_issues boolean DEFAULT true, max_rows integer DEFAULT 1000)
RETURNS TABLE(byte_position integer, byte_width integer, raw bytea, unicode_scalar integer,
              canonical_code integer, status text)
AS 'MODULE_PATHNAME', 'pg_jis_scan_cp932'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION canonicalize_cp932(value bytea)
RETURNS bytea AS 'MODULE_PATHNAME', 'pg_jis_canonicalize_cp932'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION first_invalid_cp932(value bytea)
RETURNS integer AS 'MODULE_PATHNAME', 'pg_jis_cp932_first_invalid'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION inspect_unit(value text, OUT unicode_scalars integer[],
    OUT repertoire_mask integer, OUT jis0208_level integer, OUT jis0213_plane integer,
    OUT cp932_code integer)
RETURNS record AS 'MODULE_PATHNAME', 'pg_jis_inspect_unit'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION preview_replace_from_json(value text, target text, mapping jsonb,
                      allow_ascii boolean DEFAULT false, max_rows integer DEFAULT 1000)
RETURNS TABLE (scalar_position integer, utf8_byte_position integer, scalar_count integer,
               original text, replacement text, status text)
AS 'MODULE_PATHNAME', 'pg_jis_preview_replacements'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION diagnose_cp932(value text, max_bytes bigint,
    OUT status text, OUT bytes_before bigint,
    OUT scalar_position integer, OUT utf8_byte_position integer)
RETURNS record AS 'MODULE_PATHNAME', 'pg_jis_cp932_diagnose'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION audit_summary(inputs text[], target text, example_limit integer DEFAULT 10, allow_ascii boolean DEFAULT false,
    OUT ok boolean, OUT total_rows bigint, OUT null_rows bigint,
    OUT invalid_rows bigint, OUT invalid_units bigint, OUT example_indexes integer[])
RETURNS record AS 'MODULE_PATHNAME', 'pg_jis_audit_summary'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION keep_chars(value text, target text, allow_ascii boolean DEFAULT false)
RETURNS text AS 'MODULE_PATHNAME', 'pg_jis_keep_chars'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION drop_chars(value text, target text, allow_ascii boolean DEFAULT false)
RETURNS text AS 'MODULE_PATHNAME', 'pg_jis_drop_chars'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION is_in_charset(value text, charset_table regclass, token_column name)
RETURNS boolean AS 'MODULE_PATHNAME', 'pg_jis_is_in_charset'
LANGUAGE C STABLE STRICT PARALLEL UNSAFE;

CREATE FUNCTION keep_chars_in_charset(value text, charset_table regclass, token_column name)
RETURNS text AS 'MODULE_PATHNAME', 'pg_jis_keep_chars_in_charset'
LANGUAGE C STABLE STRICT SECURITY INVOKER PARALLEL UNSAFE;

CREATE FUNCTION drop_chars_in_charset(value text, charset_table regclass, token_column name)
RETURNS text AS 'MODULE_PATHNAME', 'pg_jis_drop_chars_in_charset'
LANGUAGE C STABLE STRICT SECURITY INVOKER PARALLEL UNSAFE;

CREATE FUNCTION diagnose_charset(value text, charset_table regclass, token_column name,
    OUT ok boolean, OUT invalid_count integer,
    OUT first_invalid_scalar_position integer, OUT first_invalid_utf8_byte_position integer)
RETURNS record AS 'MODULE_PATHNAME', 'pg_jis_charset_diagnose'
LANGUAGE C STABLE STRICT PARALLEL UNSAFE;

CREATE FUNCTION replace_from_table(value text, mapping_table regclass, source_column name,
    destination_column name, chain boolean DEFAULT false)
RETURNS text AS 'MODULE_PATHNAME', 'pg_jis_replace_from_table_chain'
LANGUAGE C STABLE STRICT SECURITY INVOKER PARALLEL UNSAFE;

CREATE FUNCTION degrade_from_table(value text, mapping_table regclass, source_column name,
    destination_column name, target text, allow_ascii boolean DEFAULT false, chain boolean DEFAULT false,
    require_valid boolean DEFAULT false)
RETURNS text AS 'MODULE_PATHNAME', 'pg_jis_degrade_from_table_chain'
LANGUAGE C STABLE STRICT SECURITY INVOKER PARALLEL UNSAFE;

CREATE FUNCTION audit_charset_table(charset_table regclass, token_column name, example_limit integer DEFAULT 100)
RETURNS TABLE(issue text, source_key text, replacement text, occurrence_count integer,
              issue_groups integer, usable boolean)
AS 'MODULE_PATHNAME', 'pg_jis_audit_charset_table'
LANGUAGE C STABLE STRICT PARALLEL UNSAFE;

CREATE FUNCTION audit_map_table(mapping_table regclass, source_column name, destination_column name, example_limit integer DEFAULT 100)
RETURNS TABLE(issue text, source_key text, replacement text, occurrence_count integer,
              issue_groups integer, usable boolean)
AS 'MODULE_PATHNAME', 'pg_jis_audit_map_table'
LANGUAGE C STABLE STRICT PARALLEL UNSAFE;

CREATE FUNCTION audit_degrade_table(mapping_table regclass, source_column name, destination_column name,
    target text, allow_ascii boolean DEFAULT false, chain boolean DEFAULT false, example_limit integer DEFAULT 100)
RETURNS TABLE(issue text, source_key text, replacement text, occurrence_count integer,
              issue_groups integer, usable boolean, first_invalid_scalar_position integer)
AS 'MODULE_PATHNAME', 'pg_jis_audit_degrade_table'
LANGUAGE C STABLE STRICT SECURITY INVOKER PARALLEL UNSAFE;

CREATE FUNCTION prepare_charset_rows(charset_table regclass, token_column name)
RETURNS TABLE(source_key text)
AS 'MODULE_PATHNAME', 'pg_jis_structured_charset'
LANGUAGE C STABLE STRICT PARALLEL UNSAFE;

CREATE FUNCTION prepare_map_rows(mapping_table regclass, source_column name, destination_column name)
RETURNS TABLE(source_key text, replacement text)
AS 'MODULE_PATHNAME', 'pg_jis_structured_map'
LANGUAGE C STABLE STRICT PARALLEL UNSAFE;

CREATE FUNCTION clip_cp932(value text, max_bytes bigint)
RETURNS text AS 'MODULE_PATHNAME', 'pg_jis_clip_cp932'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;
CREATE FUNCTION replace_batch_from_table(inputs text[], mapping_table regclass, source_column name, destination_column name, chain boolean DEFAULT false)
RETURNS text[]
AS 'MODULE_PATHNAME', 'pg_jis_replace_batch_from_table'
LANGUAGE C STABLE STRICT SECURITY INVOKER PARALLEL UNSAFE;

CREATE FUNCTION degrade_batch_from_table(inputs text[], mapping_table regclass, source_column name, destination_column name, target text, allow_ascii boolean DEFAULT false, chain boolean DEFAULT false, require_valid boolean DEFAULT false)
RETURNS text[]
AS 'MODULE_PATHNAME', 'pg_jis_degrade_batch_from_table'
LANGUAGE C STABLE STRICT SECURITY INVOKER PARALLEL UNSAFE;

CREATE FUNCTION diagnose_charset_batch(inputs text[], charset_table regclass, token_column name)
RETURNS TABLE(input_index integer, ok boolean, invalid_count integer,
              first_invalid_scalar_position integer, first_invalid_utf8_byte_position integer)
AS 'MODULE_PATHNAME', 'pg_jis_diagnose_charset_batch'
LANGUAGE C STABLE STRICT PARALLEL UNSAFE;
CREATE FUNCTION preview_replace_from_table(value text, mapping_table regclass, source_column name, destination_column name, max_matches integer DEFAULT 100, chain boolean DEFAULT false)
RETURNS TABLE(scalar_position integer, utf8_byte_position integer, source text, replacement text)
AS 'MODULE_PATHNAME', 'pg_jis_preview_replace_from_table'
LANGUAGE C STABLE STRICT SECURITY INVOKER PARALLEL UNSAFE;

CREATE FUNCTION scan_charset(value text, charset_table regclass, token_column name,
    only_invalid boolean DEFAULT true, max_rows integer DEFAULT 1000)
RETURNS TABLE(scalar_position integer, utf8_byte_position integer, unit text, scalar_count integer, valid boolean)
AS 'MODULE_PATHNAME', 'pg_jis_scan_charset'
LANGUAGE C STABLE STRICT SECURITY INVOKER PARALLEL UNSAFE;

CREATE FUNCTION keep_batch_in_charset(inputs text[], charset_table regclass, token_column name)
RETURNS text[] AS 'MODULE_PATHNAME', 'pg_jis_keep_batch_in_charset'
LANGUAGE C STABLE STRICT SECURITY INVOKER PARALLEL UNSAFE;

CREATE FUNCTION drop_batch_in_charset(inputs text[], charset_table regclass, token_column name)
RETURNS text[] AS 'MODULE_PATHNAME', 'pg_jis_drop_batch_in_charset'
LANGUAGE C STABLE STRICT SECURITY INVOKER PARALLEL UNSAFE;

CREATE FUNCTION preview_degrade_from_table(value text, mapping_table regclass, source_column name,
    destination_column name, target text, allow_ascii boolean DEFAULT false,
    max_matches integer DEFAULT 100, chain boolean DEFAULT false)
RETURNS TABLE(scalar_position integer, utf8_byte_position integer, source text, replacement text)
AS 'MODULE_PATHNAME', 'pg_jis_preview_degrade_from_table'
LANGUAGE C STABLE STRICT SECURITY INVOKER PARALLEL UNSAFE;
