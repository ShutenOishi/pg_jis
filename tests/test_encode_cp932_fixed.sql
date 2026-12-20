DO $$
DECLARE d text;
BEGIN
  IF jis_ext.encode_cp932_fixed('日A', field_bytes => 5) <> '\x93fa412020'::bytea
      OR jis_ext.encode_cp932_fixed('Aｶﾞ', 3) <> '\x41b6de'::bytea
      OR jis_ext.encode_cp932_fixed('A ', 3) <> '\x412020'::bytea
      OR jis_ext.encode_cp932_fixed('', 3) <> '\x202020'::bytea
      OR jis_ext.encode_cp932_fixed('', 0) <> ''::bytea
      OR jis_ext.encode_cp932_fixed('A', NULL) IS NOT NULL
      OR jis_ext.encode_cp932_fixed(NULL, 1) IS NOT NULL
  THEN RAISE EXCEPTION 'incorrect fixed-width CP932 payload or NULL handling'; END IF;

  IF jis_ext.encode_cp932_fixed(jis_ext.clip_cp932('日AB', 3), 3) <> '\x93fa41'::bytea
      OR jis_ext.encode_cp932_fixed('AB', 3) || jis_ext.encode_cp932_fixed('日', 4)
          <> '\x41422093fa2020'::bytea
  THEN RAISE EXCEPTION 'incorrect clipped or concatenated CP932 fields'; END IF;

  BEGIN
    PERFORM jis_ext.encode_cp932_fixed('日A本', 4);
    RAISE EXCEPTION 'truncation did not raise an error';
  EXCEPTION WHEN string_data_right_truncation THEN
    GET STACKED DIAGNOSTICS d = PG_EXCEPTION_DETAIL;
    IF d <> 'First scalar exceeding the field width is at position 3 (UTF-8 byte 5).'
    THEN RAISE EXCEPTION 'overflow reported wrong position: %', d; END IF;
  END;
  BEGIN
    PERFORM jis_ext.encode_cp932_fixed('日😀', 2);
    RAISE EXCEPTION 'unrepresentable scalar at exact width did not raise an error';
  EXCEPTION WHEN untranslatable_character THEN NULL;
  END;
  BEGIN
    PERFORM jis_ext.encode_cp932_fixed('日😀', 1);
    RAISE EXCEPTION 'did not report the first failing scalar';
  EXCEPTION WHEN string_data_right_truncation THEN NULL;
  END;
  BEGIN
    PERFORM jis_ext.encode_cp932_fixed('A', 0);
    RAISE EXCEPTION 'nonempty field accepted with width zero';
  EXCEPTION WHEN string_data_right_truncation THEN NULL;
  END;
  BEGIN
    PERFORM jis_ext.encode_cp932_fixed('', -1);
    RAISE EXCEPTION 'width below zero accepted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  BEGIN
    PERFORM jis_ext.encode_cp932_fixed('', 33554433);
    RAISE EXCEPTION 'width above 32 MiB accepted';
  EXCEPTION WHEN program_limit_exceeded THEN NULL;
  END;
  IF octet_length(jis_ext.encode_cp932_fixed('', 33554432)) <> 33554432
  THEN RAISE EXCEPTION '32 MiB field has wrong length'; END IF;

  -- Exercise both a TOAST-sized input and the encoder's interrupt counter.
  IF jis_ext.encode_cp932_fixed(repeat('日Aｶﾞ', 2049), 10249)
     <> jis_ext.encode_cp932(repeat('日Aｶﾞ', 2049)) || '\x20202020'::bytea
  THEN RAISE EXCEPTION 'large multi-byte payload differs'; END IF;
END
$$;
