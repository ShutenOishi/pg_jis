-- Shared by the Japanese/English Pages and PDFs. Run in a disposable UTF-8 database
-- after CREATE EXTENSION pg_jis. Named examples can be copied individually.
BEGIN;
-- fixture:begin
CREATE TEMP TABLE pg_jis_demo_charset (token text);
INSERT INTO pg_jis_demo_charset VALUES ('A'), ('漢');
CREATE TEMP TABLE pg_jis_demo_map (src text, dst text);
INSERT INTO pg_jis_demo_map VALUES ('A', 'B'), ('髙', '高');
-- fixture:end

-- api:is_valid
SELECT jis_ext.is_valid('漢字', '0208');
-- api:first_invalid
SELECT jis_ext.first_invalid(U&'漢\+01F600', 'cp932');
-- api:diagnose
SELECT * FROM jis_ext.diagnose(U&'漢\+01F600', 'cp932');
-- api:invalid_count
SELECT jis_ext.invalid_count(U&'漢\+01F600', 'cp932');
-- api:unit_mask
SELECT jis_ext.unit_mask('漢');
-- api:matching_profiles
SELECT jis_ext.matching_profiles('漢字');
-- api:rank_invalid_units
SELECT * FROM jis_ext.rank_invalid_units(U&'漢\+01F600\+01F600', 'cp932');
-- api:replace_invalid
SELECT jis_ext.replace_invalid(U&'漢\+01F600', 'cp932', '?');
-- api:scan
SELECT * FROM jis_ext.scan(U&'漢\+01F600', 'cp932');
-- api:is_0208
SELECT jis_ext.is_0208('漢字');
-- api:is_0213
SELECT jis_ext.is_0213('漢字');
-- api:is_cp932
SELECT jis_ext.is_cp932('ｶﾞ①髙');
-- api:octet_length_cp932
SELECT jis_ext.octet_length_cp932('漢A');
-- api:fits_cp932
SELECT jis_ext.fits_cp932('漢A', 3);
-- api:audit
SELECT * FROM jis_ext.audit(ARRAY['漢', U&'\+01F600', NULL], 'cp932');
-- api:encode_cp932
SELECT encode(jis_ext.encode_cp932('漢A'), 'hex');
-- api:encode_cp932_fixed
SELECT encode(jis_ext.encode_cp932_fixed('A', 3), 'hex');
-- api:decode_cp932
SELECT jis_ext.decode_cp932(decode('41', 'hex'));
-- api:decode_cp932_record
SELECT jis_ext.decode_cp932_record(decode('412042', 'hex'), ARRAY[2,1]);
-- api:encode_cp932_record
SELECT encode(jis_ext.encode_cp932_record(ARRAY['A','B'], ARRAY[2,1]), 'hex');
-- api:is_valid_cp932_record
SELECT jis_ext.is_valid_cp932_record(decode('41fa40', 'hex'), ARRAY[1,2]);
-- api:diagnose_cp932_record
SELECT * FROM jis_ext.diagnose_cp932_record(decode('41fa', 'hex'), ARRAY[1,2]);
-- api:is_canonical_cp932
SELECT jis_ext.is_canonical_cp932(decode('fa40', 'hex'));
-- api:fits_cp932_record
SELECT jis_ext.fits_cp932_record(ARRAY['A','BC'], ARRAY[1,2]);
-- api:diagnose_cp932_fields
SELECT * FROM jis_ext.diagnose_cp932_fields(ARRAY['A','BC'], ARRAY[1,2]);
-- api:scan_cp932
SELECT * FROM jis_ext.scan_cp932(decode('41fa40', 'hex'), false);
-- api:canonicalize_cp932
SELECT encode(jis_ext.canonicalize_cp932(decode('fa40', 'hex')), 'hex');
-- api:first_invalid_cp932
SELECT jis_ext.first_invalid_cp932(decode('4181', 'hex'));
-- api:inspect_unit
SELECT * FROM jis_ext.inspect_unit('漢');
-- api:preview_replace_from_json
SELECT * FROM jis_ext.preview_replace_from_json(
  U&'漢\+01F600', 'cp932', jsonb_build_object(U&'\+01F600', '?')
);
-- api:diagnose_cp932
SELECT * FROM jis_ext.diagnose_cp932(U&'漢\+01F600', 10);
-- api:audit_summary
SELECT * FROM jis_ext.audit_summary(ARRAY['漢',U&'\+01F600',NULL], 'cp932');
-- api:keep_chars
SELECT jis_ext.keep_chars(U&'漢\+01F600', 'cp932');
-- api:drop_chars
SELECT jis_ext.drop_chars(U&'漢\+01F600', 'cp932');
-- api:is_in_charset
SELECT jis_ext.is_in_charset('漢A', 'pg_temp.pg_jis_demo_charset', 'token');
-- api:keep_chars_in_charset
SELECT jis_ext.keep_chars_in_charset(
  '漢AB', 'pg_temp.pg_jis_demo_charset', 'token'
);
-- api:drop_chars_in_charset
SELECT jis_ext.drop_chars_in_charset(
  '漢AB', 'pg_temp.pg_jis_demo_charset', 'token'
);
-- api:diagnose_charset
SELECT * FROM jis_ext.diagnose_charset(
  '漢AB', 'pg_temp.pg_jis_demo_charset', 'token'
);
-- api:replace_from_table
SELECT jis_ext.replace_from_table('A髙', 'pg_temp.pg_jis_demo_map', 'src', 'dst');
-- api:degrade_from_table
SELECT jis_ext.degrade_from_table(
  'A髙', 'pg_temp.pg_jis_demo_map', 'src', 'dst', 'cp932'
);
-- api:audit_charset_table
SELECT * FROM jis_ext.audit_charset_table('pg_temp.pg_jis_demo_charset', 'token');
-- api:audit_map_table
SELECT * FROM jis_ext.audit_map_table('pg_temp.pg_jis_demo_map', 'src', 'dst');
-- api:audit_degrade_table
SELECT * FROM jis_ext.audit_degrade_table(
  'pg_temp.pg_jis_demo_map', 'src', 'dst', 'cp932'
);
-- api:prepare_charset_rows
SELECT * FROM jis_ext.prepare_charset_rows('pg_temp.pg_jis_demo_charset', 'token');
-- api:prepare_map_rows
SELECT * FROM jis_ext.prepare_map_rows('pg_temp.pg_jis_demo_map', 'src', 'dst');
-- api:clip_cp932
SELECT jis_ext.clip_cp932('漢A', 2);
-- api:replace_batch_from_table
SELECT jis_ext.replace_batch_from_table(
  ARRAY['A','髙',NULL], 'pg_temp.pg_jis_demo_map', 'src', 'dst'
);
-- api:degrade_batch_from_table
SELECT jis_ext.degrade_batch_from_table(
  ARRAY['A','髙',NULL], 'pg_temp.pg_jis_demo_map', 'src', 'dst', 'cp932'
);
-- api:diagnose_charset_batch
SELECT * FROM jis_ext.diagnose_charset_batch(
  ARRAY['A','B',NULL], 'pg_temp.pg_jis_demo_charset', 'token'
);
-- api:preview_replace_from_table
SELECT * FROM jis_ext.preview_replace_from_table(
  'A髙', 'pg_temp.pg_jis_demo_map', 'src', 'dst'
);
-- api:scan_charset
SELECT * FROM jis_ext.scan_charset(
  '漢AB', 'pg_temp.pg_jis_demo_charset', 'token'
);
-- api:keep_batch_in_charset
SELECT jis_ext.keep_batch_in_charset(
  ARRAY['AB','漢',NULL], 'pg_temp.pg_jis_demo_charset', 'token'
);
-- api:drop_batch_in_charset
SELECT jis_ext.drop_batch_in_charset(
  ARRAY['AB','漢',NULL], 'pg_temp.pg_jis_demo_charset', 'token'
);
-- api:preview_degrade_from_table
SELECT * FROM jis_ext.preview_degrade_from_table(
  'A髙', 'pg_temp.pg_jis_demo_map', 'src', 'dst', 'cp932'
);
-- api:end
ROLLBACK;
