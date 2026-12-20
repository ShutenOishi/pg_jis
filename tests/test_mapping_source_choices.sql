-- Cover each pinned compatibility override and both canonical representatives.
DO $$
DECLARE d record;
BEGIN
    IF (jis_ext.unit_mask(U&'\005C') & 31) IS DISTINCT FROM 0
       OR (jis_ext.unit_mask(U&'\FF3C') & 31) IS DISTINCT FROM 5
       OR (jis_ext.unit_mask(U&'\007E') & 31) IS DISTINCT FROM 0
       OR (jis_ext.unit_mask(U&'\FF5E') & 31) IS DISTINCT FROM 4
       OR jis_ext.is_0208(U&'\005C', true) IS DISTINCT FROM true
       OR jis_ext.is_0213(U&'\007E', true) IS DISTINCT FROM true
       OR jis_ext.replace_invalid(U&'\FF3C\005C', '0208', '') IS DISTINCT FROM U&'\FF3C'
       OR jis_ext.first_invalid(U&'\FF5E\007E', '0213') IS DISTINCT FROM 2
    THEN RAISE EXCEPTION 'fixed fullwidth profile mismatch'; END IF;

    IF jis_ext.decode_cp932('\xeeef') IS DISTINCT FROM U&'\2170'
       OR jis_ext.decode_cp932('\xfa40') IS DISTINCT FROM U&'\2170'
       OR jis_ext.encode_cp932(U&'\2170') IS DISTINCT FROM '\xeeef'::bytea
       OR jis_ext.is_canonical_cp932('\xeeef') IS DISTINCT FROM true
       OR jis_ext.is_canonical_cp932('\xfa40') IS DISTINCT FROM false
       OR jis_ext.canonicalize_cp932('\xfa40') IS DISTINCT FROM '\xeeef'::bytea
       OR jis_ext.fits_cp932_record(ARRAY[U&'\2170'],ARRAY[1]) IS DISTINCT FROM false
       OR jis_ext.encode_cp932_record(ARRAY[U&'\2170'],ARRAY[2]) IS DISTINCT FROM '\xeeef'::bytea
       OR (jis_ext.diagnose_cp932_record('\x41fa4042',ARRAY[1,2,1])).status IS DISTINCT FROM 'ok'
    THEN RAISE EXCEPTION 'CP932 duplicate mapping policy mismatch'; END IF;
    SELECT * INTO d FROM jis_ext.diagnose_cp932_record('\x41fa4042',ARRAY[2,2]);
    IF ROW(d.status,d.field_index,d.field_byte_position,d.record_byte_position)
         IS DISTINCT FROM ROW('invalid_codeword'::text,1,2,2)
    THEN RAISE EXCEPTION 'CP932 split diagnostic mismatch'; END IF;
END $$;
