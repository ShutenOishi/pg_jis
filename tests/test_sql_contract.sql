-- The fixed DB 1.0 contract is independent of what the installer creates.
BEGIN;
SET LOCAL search_path = pg_catalog;
DO $catalog$
DECLARE differences text;
BEGIN
    WITH expected(function_name, input_types, input_names, output_columns,
                  return_type, returns_set, default_expressions, default_count,
                  volatility, parallel_mode, implementation) AS (
        VALUES
        ('is_valid', 'text, text, boolean', 'value, target, allow_ascii', '', 'boolean', false, 'false', 1, 'i', 's', 'pg_jis_is'),
        ('first_invalid', 'text, text, boolean', 'value, target, allow_ascii', '', 'integer', false, 'false', 1, 'i', 's', 'pg_jis_first_invalid'),
        ('diagnose', 'text, text, boolean', 'value, target, allow_ascii', 'o:ok boolean, o:invalid_count integer, o:first_invalid_scalar_position integer, o:first_invalid_utf8_byte_position integer', 'record', false, 'false', 1, 'i', 's', 'pg_jis_diagnose'),
        ('invalid_count', 'text, text, boolean', 'value, target, allow_ascii', '', 'integer', false, 'false', 1, 'i', 's', 'pg_jis_invalid_count'),
        ('unit_mask', 'text', 'unit', '', 'integer', false, '', 0, 'i', 's', 'pg_jis_mask'),
        ('matching_profiles', 'text, boolean', 'value, allow_ascii', '', 'text[]', false, 'false', 1, 'i', 's', 'pg_jis_matching_profiles'),
        ('rank_invalid_units', 'text, text, integer, boolean', 'value, target, max_rows, allow_ascii', 't:unit text, t:occurrences integer, t:first_scalar_position integer, t:first_utf8_byte_position integer', 'record', true, '100, false', 2, 'i', 's', 'pg_jis_rank_invalid_units'),
        ('replace_invalid', 'text, text, text, boolean', 'value, target, replacement, allow_ascii', '', 'text', false, 'false', 1, 'i', 's', 'pg_jis_replace_invalid'),
        ('scan', 'text, text, boolean, boolean, integer', 'value, target, allow_ascii, only_invalid, max_rows', 't:scalar_position integer, t:utf8_byte_position integer, t:unit text, t:scalar_count integer, t:repertoire_mask integer, t:valid boolean', 'record', true, 'false, true, 1000', 3, 'i', 's', 'pg_jis_scan'),
        ('is_0208', 'text, boolean', 'value, allow_ascii', '', 'boolean', false, 'false', 1, 'i', 's', 'sql'),
        ('is_0213', 'text, boolean', 'value, allow_ascii', '', 'boolean', false, 'false', 1, 'i', 's', 'sql'),
        ('is_cp932', 'text', 'value', '', 'boolean', false, '', 0, 'i', 's', 'sql'),
        ('octet_length_cp932', 'text', 'value', '', 'bigint', false, '', 0, 'i', 's', 'pg_jis_cp932_octet_length'),
        ('fits_cp932', 'text, bigint', 'value, max_bytes', '', 'boolean', false, '', 0, 'i', 's', 'pg_jis_cp932_fits'),
        ('audit', 'text[], text, boolean', 'inputs, target, allow_ascii', 't:input_index integer, t:valid boolean, t:invalid_count integer, t:first_invalid_scalar_position integer, t:first_invalid_utf8_byte_position integer', 'record', true, 'false', 1, 'i', 's', 'pg_jis_audit'),
        ('encode_cp932', 'text', 'value', '', 'bytea', false, '', 0, 'i', 's', 'pg_jis_cp932_encode'),
        ('encode_cp932_fixed', 'text, bigint', 'value, field_bytes', '', 'bytea', false, '', 0, 'i', 's', 'pg_jis_encode_cp932_fixed'),
        ('decode_cp932', 'bytea', 'value', '', 'text', false, '', 0, 'i', 's', 'pg_jis_cp932_decode'),
        ('decode_cp932_record', 'bytea, integer[]', 'value, field_widths', '', 'text[]', false, '', 0, 'i', 's', 'pg_jis_decode_cp932_record'),
        ('encode_cp932_record', 'text[], integer[]', 'field_values, field_widths', '', 'bytea', false, '', 0, 'i', 's', 'pg_jis_encode_cp932_record'),
        ('is_valid_cp932_record', 'bytea, integer[]', 'value, field_widths', '', 'boolean', false, '', 0, 'i', 's', 'pg_jis_is_valid_cp932_record'),
        ('diagnose_cp932_record', 'bytea, integer[]', 'value, field_widths', 'o:status text, o:field_index integer, o:field_byte_position integer, o:record_byte_position integer', 'record', false, '', 0, 'i', 's', 'pg_jis_diagnose_cp932_record'),
        ('is_canonical_cp932', 'bytea', 'value', '', 'boolean', false, '', 0, 'i', 's', 'pg_jis_is_canonical_cp932'),
        ('fits_cp932_record', 'text[], integer[]', 'field_values, field_widths', '', 'boolean', false, '', 0, 'i', 's', 'pg_jis_fits_cp932_record'),
        ('diagnose_cp932_fields', 'text[], integer[]', 'field_values, field_widths', 't:field_index integer, t:status text, t:field_width integer, t:bytes_before integer, t:first_invalid_scalar_position integer, t:first_invalid_utf8_byte_position integer', 'record', true, '', 0, 'i', 's', 'pg_jis_diagnose_cp932_fields'),
        ('scan_cp932', 'bytea, boolean, integer', 'value, only_issues, max_rows', 't:byte_position integer, t:byte_width integer, t:raw bytea, t:unicode_scalar integer, t:canonical_code integer, t:status text', 'record', true, 'true, 1000', 2, 'i', 's', 'pg_jis_scan_cp932'),
        ('canonicalize_cp932', 'bytea', 'value', '', 'bytea', false, '', 0, 'i', 's', 'pg_jis_canonicalize_cp932'),
        ('first_invalid_cp932', 'bytea', 'value', '', 'integer', false, '', 0, 'i', 's', 'pg_jis_cp932_first_invalid'),
        ('inspect_unit', 'text', 'value', 'o:unicode_scalars integer[], o:repertoire_mask integer, o:jis0208_level integer, o:jis0213_plane integer, o:cp932_code integer', 'record', false, '', 0, 'i', 's', 'pg_jis_inspect_unit'),
        ('preview_replace_from_json', 'text, text, jsonb, boolean, integer', 'value, target, mapping, allow_ascii, max_rows', 't:scalar_position integer, t:utf8_byte_position integer, t:scalar_count integer, t:original text, t:replacement text, t:status text', 'record', true, 'false, 1000', 2, 'i', 's', 'pg_jis_preview_replacements'),
        ('diagnose_cp932', 'text, bigint', 'value, max_bytes', 'o:status text, o:bytes_before bigint, o:scalar_position integer, o:utf8_byte_position integer', 'record', false, '', 0, 'i', 's', 'pg_jis_cp932_diagnose'),
        ('audit_summary', 'text[], text, integer, boolean', 'inputs, target, example_limit, allow_ascii', 'o:ok boolean, o:total_rows bigint, o:null_rows bigint, o:invalid_rows bigint, o:invalid_units bigint, o:example_indexes integer[]', 'record', false, '10, false', 2, 'i', 's', 'pg_jis_audit_summary'),
        ('keep_chars', 'text, text, boolean', 'value, target, allow_ascii', '', 'text', false, 'false', 1, 'i', 's', 'pg_jis_keep_chars'),
        ('drop_chars', 'text, text, boolean', 'value, target, allow_ascii', '', 'text', false, 'false', 1, 'i', 's', 'pg_jis_drop_chars'),
        ('is_in_charset', 'text, regclass, name', 'value, charset_table, token_column', '', 'boolean', false, '', 0, 's', 'u', 'pg_jis_is_in_charset'),
        ('keep_chars_in_charset', 'text, regclass, name', 'value, charset_table, token_column', '', 'text', false, '', 0, 's', 'u', 'pg_jis_keep_chars_in_charset'),
        ('drop_chars_in_charset', 'text, regclass, name', 'value, charset_table, token_column', '', 'text', false, '', 0, 's', 'u', 'pg_jis_drop_chars_in_charset'),
        ('diagnose_charset', 'text, regclass, name', 'value, charset_table, token_column', 'o:ok boolean, o:invalid_count integer, o:first_invalid_scalar_position integer, o:first_invalid_utf8_byte_position integer', 'record', false, '', 0, 's', 'u', 'pg_jis_charset_diagnose'),
        ('replace_from_table', 'text, regclass, name, name, boolean', 'value, mapping_table, source_column, destination_column, chain', '', 'text', false, 'false', 1, 's', 'u', 'pg_jis_replace_from_table_chain'),
        ('degrade_from_table', 'text, regclass, name, name, text, boolean, boolean, boolean', 'value, mapping_table, source_column, destination_column, target, allow_ascii, chain, require_valid', '', 'text', false, 'false, false, false', 3, 's', 'u', 'pg_jis_degrade_from_table_chain'),
        ('audit_charset_table', 'regclass, name, integer', 'charset_table, token_column, example_limit', 't:issue text, t:source_key text, t:replacement text, t:occurrence_count integer, t:issue_groups integer, t:usable boolean', 'record', true, '100', 1, 's', 'u', 'pg_jis_audit_charset_table'),
        ('audit_map_table', 'regclass, name, name, integer', 'mapping_table, source_column, destination_column, example_limit', 't:issue text, t:source_key text, t:replacement text, t:occurrence_count integer, t:issue_groups integer, t:usable boolean', 'record', true, '100', 1, 's', 'u', 'pg_jis_audit_map_table'),
        ('audit_degrade_table', 'regclass, name, name, text, boolean, boolean, integer', 'mapping_table, source_column, destination_column, target, allow_ascii, chain, example_limit', 't:issue text, t:source_key text, t:replacement text, t:occurrence_count integer, t:issue_groups integer, t:usable boolean, t:first_invalid_scalar_position integer', 'record', true, 'false, false, 100', 3, 's', 'u', 'pg_jis_audit_degrade_table'),
        ('prepare_charset_rows', 'regclass, name', 'charset_table, token_column', 't:source_key text', 'text', true, '', 0, 's', 'u', 'pg_jis_structured_charset'),
        ('prepare_map_rows', 'regclass, name, name', 'mapping_table, source_column, destination_column', 't:source_key text, t:replacement text', 'record', true, '', 0, 's', 'u', 'pg_jis_structured_map'),
        ('clip_cp932', 'text, bigint', 'value, max_bytes', '', 'text', false, '', 0, 'i', 's', 'pg_jis_clip_cp932'),
        ('replace_batch_from_table', 'text[], regclass, name, name, boolean', 'inputs, mapping_table, source_column, destination_column, chain', '', 'text[]', false, 'false', 1, 's', 'u', 'pg_jis_replace_batch_from_table'),
        ('degrade_batch_from_table', 'text[], regclass, name, name, text, boolean, boolean, boolean', 'inputs, mapping_table, source_column, destination_column, target, allow_ascii, chain, require_valid', '', 'text[]', false, 'false, false, false', 3, 's', 'u', 'pg_jis_degrade_batch_from_table'),
        ('diagnose_charset_batch', 'text[], regclass, name', 'inputs, charset_table, token_column', 't:input_index integer, t:ok boolean, t:invalid_count integer, t:first_invalid_scalar_position integer, t:first_invalid_utf8_byte_position integer', 'record', true, '', 0, 's', 'u', 'pg_jis_diagnose_charset_batch'),
        ('preview_replace_from_table', 'text, regclass, name, name, integer, boolean', 'value, mapping_table, source_column, destination_column, max_matches, chain', 't:scalar_position integer, t:utf8_byte_position integer, t:source text, t:replacement text', 'record', true, '100, false', 2, 's', 'u', 'pg_jis_preview_replace_from_table'),
        ('scan_charset', 'text, regclass, name, boolean, integer', 'value, charset_table, token_column, only_invalid, max_rows', 't:scalar_position integer, t:utf8_byte_position integer, t:unit text, t:scalar_count integer, t:valid boolean', 'record', true, 'true, 1000', 2, 's', 'u', 'pg_jis_scan_charset'),
        ('keep_batch_in_charset', 'text[], regclass, name', 'inputs, charset_table, token_column', '', 'text[]', false, '', 0, 's', 'u', 'pg_jis_keep_batch_in_charset'),
        ('drop_batch_in_charset', 'text[], regclass, name', 'inputs, charset_table, token_column', '', 'text[]', false, '', 0, 's', 'u', 'pg_jis_drop_batch_in_charset'),
        ('preview_degrade_from_table', 'text, regclass, name, name, text, boolean, integer, boolean', 'value, mapping_table, source_column, destination_column, target, allow_ascii, max_matches, chain', 't:scalar_position integer, t:utf8_byte_position integer, t:source text, t:replacement text', 'record', true, 'false, 100, false', 3, 's', 'u', 'pg_jis_preview_degrade_from_table')
    ),
    installed AS (
        SELECT p.proname::text AS function_name,
               oidvectortypes(p.proargtypes) AS input_types,
               array_to_string(p.proargnames[1:p.pronargs], ', ') AS input_names,
               coalesce((SELECT string_agg(format('%s:%s %s',
                          p.proargmodes[a.pos], p.proargnames[a.pos],
                          format_type(a.type_oid, NULL)), ', ' ORDER BY a.pos)
                         FROM unnest(p.proallargtypes) WITH ORDINALITY AS a(type_oid, pos)
                         WHERE a.pos > p.pronargs), '') AS output_columns,
               format_type(p.prorettype, NULL) AS return_type, p.proretset AS returns_set,
               coalesce(pg_get_expr(p.proargdefaults, 0), '') AS default_expressions,
               p.pronargdefaults::integer AS default_count,
               p.provolatile::text AS volatility, p.proparallel::text AS parallel_mode,
               CASE
                   WHEN l.lanname = 'c' THEN p.prosrc
                   WHEN l.lanname = 'sql' AND p.prosqlbody IS NOT NULL THEN 'sql'
               END AS implementation,
               p.prokind = 'f' AND p.proisstrict AND NOT p.prosecdef
                   AND p.proconfig IS NULL AND p.provariadic = 0
                   AND n.nspname = 'jis_ext' AND p.pronamespace = e.extnamespace AS common_flags
        FROM pg_extension e
        JOIN pg_depend d ON d.refclassid = 'pg_extension'::regclass AND d.refobjid = e.oid
            AND d.classid = 'pg_proc'::regclass AND d.objsubid = 0 AND d.deptype = 'e'
        JOIN pg_proc p ON p.oid = d.objid
        JOIN pg_namespace n ON n.oid = p.pronamespace
        JOIN pg_language l ON l.oid = p.prolang
        WHERE e.extname = 'pg_jis'
    )
    SELECT string_agg(format('%s(%s): %s', function_name, input_types,
        CASE WHEN e.function_name IS NULL THEN 'unexpected overload'
             WHEN i.function_name IS NULL THEN 'missing overload'
             ELSE format('expected %s; installed %s', to_jsonb(e), to_jsonb(i)) END),
        E'\n' ORDER BY function_name, input_types)
    INTO differences
    FROM expected e FULL JOIN installed i USING (function_name, input_types)
    WHERE e.function_name IS NULL OR i.function_name IS NULL
       OR i.common_flags IS DISTINCT FROM true
       OR ROW(e.input_names, e.output_columns, e.return_type, e.returns_set,
              e.default_expressions, e.default_count, e.volatility, e.parallel_mode,
              e.implementation)
          IS DISTINCT FROM
          ROW(i.input_names, i.output_columns, i.return_type, i.returns_set,
              i.default_expressions, i.default_count, i.volatility, i.parallel_mode,
              i.implementation);

    IF differences IS NOT NULL THEN
        RAISE EXCEPTION 'pg_jis 1.0 catalog contract differs' USING DETAIL = differences;
    END IF;
    RAISE NOTICE 'pg_jis 1.0 catalog: all 54 signatures and attributes match';
END
$catalog$;
ROLLBACK;

-- Public SQL contract: STRICT, normal ACL/RLS, and ordinary input limits.
BEGIN;
SET LOCAL search_path=pg_catalog;
DO $$
DECLARE p record; i int; n int := 0; call text; ok boolean;
BEGIN
    FOR p IN
       SELECT ns.nspname, proc.proname, proc.proretset, proc.proargtypes, proc.pronargs
       FROM pg_catalog.pg_extension e
       JOIN pg_catalog.pg_depend d ON d.refobjid=e.oid
         AND d.refclassid='pg_catalog.pg_extension'::regclass AND d.deptype='e'
         AND d.classid='pg_catalog.pg_proc'::regclass
       JOIN pg_catalog.pg_proc proc ON proc.oid=d.objid
       JOIN pg_catalog.pg_namespace ns ON ns.oid=proc.pronamespace
       WHERE e.extname='pg_jis'
    LOOP
       FOR i IN 0..p.pronargs-1 LOOP
          SELECT format('%I.%I(%s)',p.nspname,p.proname,
            string_agg(CASE WHEN j=i THEN 'NULL::' || pg_catalog.format_type(p.proargtypes[j],NULL)
                           ELSE CASE pg_catalog.format_type(p.proargtypes[j],NULL)
                             WHEN 'text' THEN '''0208''::text'
                             WHEN 'boolean' THEN 'false::boolean'
                             WHEN 'integer' THEN '1::integer'
                             WHEN 'bigint' THEN '1::bigint'
                             WHEN 'integer[]' THEN '''{}''::integer[]'
                             WHEN 'text[]' THEN '''{}''::text[]'
                             WHEN 'bytea' THEN '''''::bytea'
                             WHEN 'regclass' THEN '''pg_catalog.pg_class''::regclass'
                             WHEN 'name' THEN '''relname''::name'
                             WHEN 'jsonb' THEN '''{}''::jsonb'
                             ELSE NULL END END, ',' ORDER BY j))
             INTO call FROM generate_series(0,p.pronargs-1) g(j);
          IF p.proretset THEN EXECUTE 'SELECT NOT EXISTS(SELECT FROM ' || call || ')' INTO ok;
          ELSE EXECUTE 'SELECT to_jsonb(' || call || ') IS NULL' INTO ok; END IF;
          IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION 'NULL contract failed: % arg %',call,i; END IF;
          n := n+1;
       END LOOP;
    END LOOP;
    IF n=0 THEN RAISE EXCEPTION 'did not inspect any extension member'; END IF;
    RAISE NOTICE 'SQL freeze: % independently null arguments exercised',n;
END $$;
ROLLBACK;

BEGIN;
CREATE ROLE jis_api_reader;
CREATE ROLE jis_api_denied;
CREATE ROLE jis_api_no_schema;
CREATE SCHEMA review_data;
CREATE TABLE review_data.tokens(token varchar, visible boolean);
CREATE TABLE review_data.rules(src varchar, dst text, visible boolean);
CREATE VIEW review_data.tokens_view AS SELECT token FROM review_data.tokens;
CREATE VIEW review_data.rules_view AS SELECT src,dst FROM review_data.rules;
INSERT INTO review_data.tokens VALUES ('日',true), ('外',false);
INSERT INTO review_data.rules VALUES ('X','日',true), ('Y','😀',false);
ALTER TABLE review_data.tokens ENABLE ROW LEVEL SECURITY;
ALTER TABLE review_data.rules ENABLE ROW LEVEL SECURITY;
CREATE POLICY token_rows ON review_data.tokens TO jis_api_reader USING (visible);
CREATE POLICY rule_rows ON review_data.rules TO jis_api_reader USING (visible);
GRANT USAGE ON SCHEMA review_data,jis_ext TO jis_api_reader,jis_api_denied;
GRANT SELECT (token) ON review_data.tokens TO jis_api_reader;
GRANT SELECT (src,dst) ON review_data.rules TO jis_api_reader;
GRANT SELECT ON review_data.tokens_view,review_data.rules_view TO jis_api_reader;
SET LOCAL search_path=pg_catalog;
SET LOCAL ROLE jis_api_reader;
DO $$
DECLARE t regclass:='review_data.tokens'; m regclass:='review_data.rules';
BEGIN
    IF NOT has_column_privilege(t,'token','SELECT') OR has_column_privilege(t,'visible','SELECT')
       OR NOT has_column_privilege(m,'src','SELECT') OR NOT has_column_privilege(m,'dst','SELECT')
       OR has_column_privilege(m,'visible','SELECT') THEN
       RAISE EXCEPTION 'unexpected fixture ACL'; END IF;
    IF NOT jis_ext.is_in_charset('日',t,'token') OR jis_ext.is_in_charset('外',t,'token')
       OR jis_ext.keep_chars_in_charset('外日',t,'token') IS DISTINCT FROM '日'
       OR jis_ext.drop_chars_in_charset('外日',t,'token') IS DISTINCT FROM '外'
       OR (jis_ext.diagnose_charset('外日',t,'token')).invalid_count IS DISTINCT FROM 1
       OR (SELECT unit FROM jis_ext.scan_charset('外日',t,'token')) IS DISTINCT FROM '外'
       OR (SELECT invalid_count FROM jis_ext.diagnose_charset_batch(ARRAY['外日'],t,'token')) IS DISTINCT FROM 1
       OR jis_ext.keep_batch_in_charset(ARRAY['外日'],t,'token') IS DISTINCT FROM ARRAY['日']
       OR jis_ext.drop_batch_in_charset(ARRAY['外日'],t,'token') IS DISTINCT FROM ARRAY['外']
       OR (SELECT source_key FROM jis_ext.prepare_charset_rows(t,'token')) IS DISTINCT FROM '日'
       OR (SELECT issue_groups FROM jis_ext.audit_charset_table(t,'token') WHERE issue='summary') IS DISTINCT FROM 0
       THEN RAISE EXCEPTION 'unexpected charset result'; END IF;
    IF jis_ext.replace_from_table('XY',m,'src','dst') IS DISTINCT FROM '日Y'
       OR jis_ext.degrade_from_table('XY',m,'src','dst','0208') IS DISTINCT FROM '日Y'
       OR jis_ext.replace_batch_from_table(ARRAY['XY'],m,'src','dst') IS DISTINCT FROM ARRAY['日Y']
       OR jis_ext.degrade_batch_from_table(ARRAY['XY'],m,'src','dst','0208') IS DISTINCT FROM ARRAY['日Y']
       OR (SELECT replacement FROM jis_ext.preview_replace_from_table('XY',m,'src','dst')) IS DISTINCT FROM '日'
       OR (SELECT replacement FROM jis_ext.preview_degrade_from_table('XY',m,'src','dst','0208')) IS DISTINCT FROM '日'
       OR (SELECT source_key FROM jis_ext.prepare_map_rows(m,'src','dst')) IS DISTINCT FROM 'X'
       OR (SELECT issue_groups FROM jis_ext.audit_map_table(m,'src','dst') WHERE issue='summary') IS DISTINCT FROM 0
       OR (SELECT issue_groups FROM jis_ext.audit_degrade_table(m,'src','dst','0208') WHERE issue='summary') IS DISTINCT FROM 0
       THEN RAISE EXCEPTION 'unexpected map result'; END IF;

    BEGIN PERFORM jis_ext.is_in_charset('日','review_data.tokens_view','token');
      RAISE EXCEPTION 'expected an ordinary table'; EXCEPTION WHEN wrong_object_type THEN NULL; END;
    BEGIN PERFORM * FROM jis_ext.audit_charset_table('review_data.tokens_view','token');
      RAISE EXCEPTION 'expected an ordinary table'; EXCEPTION WHEN wrong_object_type THEN NULL; END;
    BEGIN PERFORM jis_ext.replace_from_table('X','review_data.rules_view','src','dst');
      RAISE EXCEPTION 'expected an ordinary table'; EXCEPTION WHEN wrong_object_type THEN NULL; END;
END $$;
SET LOCAL ROLE jis_api_denied;
DO $$
BEGIN
    BEGIN PERFORM * FROM jis_ext.scan_charset('','review_data.tokens','token',max_rows=>0);
      RAISE EXCEPTION 'expected 42501'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN PERFORM * FROM jis_ext.audit_charset_table('review_data.tokens','token',example_limit=>0);
      RAISE EXCEPTION 'expected 42501'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN PERFORM * FROM jis_ext.preview_degrade_from_table('','review_data.rules','src','dst','0208',max_matches=>0);
      RAISE EXCEPTION 'expected 42501'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
SET LOCAL ROLE jis_api_no_schema;
DO $$
BEGIN
    IF has_schema_privilege('jis_ext','USAGE') OR has_schema_privilege('jis_ext','CREATE')
       THEN RAISE EXCEPTION 'unexpected schema ACL'; END IF;
    BEGIN PERFORM jis_ext.is_cp932('日');
      RAISE EXCEPTION 'expected 42501'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
ROLLBACK;

BEGIN;
SET LOCAL search_path=pg_catalog;
CREATE TEMP TABLE no_op(src text,dst text);
INSERT INTO no_op VALUES ('日','日');
DO $$
BEGIN
    IF jis_ext.is_valid('','0208') IS DISTINCT FROM true OR
       jis_ext.first_invalid('日','0208') IS DISTINCT FROM 0 OR
       jis_ext.first_invalid_cp932('\x41') IS DISTINCT FROM 0 OR
       (jis_ext.diagnose('日','0208')).first_invalid_scalar_position IS NOT NULL OR
       (SELECT first_invalid_scalar_position FROM jis_ext.audit(ARRAY['日'],'0208')) IS DISTINCT FROM 0
      THEN RAISE EXCEPTION 'OK sentinel mismatch'; END IF;
    IF (jis_ext.diagnose_cp932('A😀',1)).status IS DISTINCT FROM 'unrepresentable'
       OR jis_ext.clip_cp932('A😀',1) IS DISTINCT FROM 'A'
       OR jis_ext.clip_cp932('😀',0) IS DISTINCT FROM ''
      THEN RAISE EXCEPTION 'exact width or zero-width mismatch'; END IF;
    IF jis_ext.replace_from_table('日','pg_temp.no_op','src','dst') IS DISTINCT FROM '日'
       OR (SELECT usable FROM jis_ext.audit_map_table('pg_temp.no_op','src','dst') WHERE issue='summary') IS DISTINCT FROM false
      THEN RAISE EXCEPTION 'one-pass / chain audit mismatch'; END IF;
    IF EXISTS (SELECT FROM jis_ext.scan('','0208',max_rows=>10001)) OR
       EXISTS (SELECT FROM jis_ext.preview_replace_from_json('','0208','{}',max_rows=>10001))
       THEN RAISE EXCEPTION 'unexpected rows'; END IF;
    BEGIN PERFORM * FROM jis_ext.scan_cp932('',max_rows=>10001);
      RAISE EXCEPTION 'expected hard row bound'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
    BEGIN PERFORM * FROM jis_ext.rank_invalid_units('','0208',10001);
      RAISE EXCEPTION 'expected hard row bound'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
    IF (jis_ext.diagnose_cp932_record('\x00',ARRAY[2])).status IS DISTINCT FROM 'short_record'
       OR (jis_ext.diagnose_cp932_record('\x0000',ARRAY[1])).status IS DISTINCT FROM 'long_record'
      THEN RAISE EXCEPTION 'length did not take precedence'; END IF;
    BEGIN PERFORM jis_ext.diagnose_cp932_record('',ARRAY[33554433]);
      RAISE EXCEPTION 'expected layout limit'; EXCEPTION WHEN program_limit_exceeded THEN NULL; END;
END $$;
ROLLBACK;
