\set ON_ERROR_STOP on
CREATE EXTENSION IF NOT EXISTS pg_jis;
SET jit = off;

CREATE TEMP TABLE pg_jis_bench AS
SELECT n, repeat('日本語の文字列', 24) || (n % 100)::text AS valid_text,
       '😀' || repeat('日本語の文字列', 24) AS early_failure,
       repeat('abcdefghij', 60) || (n % 100)::text AS ascii_text
  FROM generate_series(1, 100000) AS g(n);

EXPLAIN (ANALYZE, TIMING OFF, SUMMARY ON) SELECT count(*) FROM pg_jis_bench WHERE jis_ext.is_0208(valid_text, true);

EXPLAIN (ANALYZE, TIMING OFF, SUMMARY ON) SELECT count(*) FROM pg_jis_bench WHERE jis_ext.is_0208(valid_text, true);

EXPLAIN (ANALYZE, TIMING OFF, SUMMARY ON) SELECT count(*) FROM pg_jis_bench WHERE jis_ext.is_0208(valid_text, true);

EXPLAIN (ANALYZE, TIMING OFF, SUMMARY ON) SELECT count(*) FROM pg_jis_bench WHERE octet_length(convert_to(valid_text, 'EUC_JP')) >= 0;

EXPLAIN (ANALYZE, TIMING OFF, SUMMARY ON) SELECT count(*) FROM pg_jis_bench WHERE octet_length(convert_to(valid_text, 'EUC_JP')) >= 0;

EXPLAIN (ANALYZE, TIMING OFF, SUMMARY ON) SELECT count(*) FROM pg_jis_bench WHERE octet_length(convert_to(valid_text, 'EUC_JP')) >= 0;

EXPLAIN (ANALYZE, TIMING OFF, SUMMARY ON) SELECT count(*) FROM pg_jis_bench WHERE jis_ext.is_0208(early_failure, true);

EXPLAIN (ANALYZE, TIMING OFF, SUMMARY ON) SELECT count(*) FROM pg_jis_bench WHERE jis_ext.is_0208(early_failure, true);

EXPLAIN (ANALYZE, TIMING OFF, SUMMARY ON) SELECT count(*) FROM pg_jis_bench WHERE jis_ext.is_0208(early_failure, true);

EXPLAIN (ANALYZE, TIMING OFF, SUMMARY ON) SELECT count(*) FROM pg_jis_bench WHERE jis_ext.is_0208(ascii_text, true);

EXPLAIN (ANALYZE, TIMING OFF, SUMMARY ON) SELECT count(*) FROM pg_jis_bench WHERE jis_ext.is_0208(ascii_text, true);

EXPLAIN (ANALYZE, TIMING OFF, SUMMARY ON) SELECT count(*) FROM pg_jis_bench WHERE jis_ext.is_0208(ascii_text, true);
