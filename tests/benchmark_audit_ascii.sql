SET jit = off;

CREATE TEMP TABLE audit_ascii_bench AS
SELECT n/1000 AS batch, array_agg(repeat('A3_7zZ', 96) || '日😀' || n::text ORDER BY n) AS words
  FROM generate_series(0,99999) n GROUP BY 1;

SELECT sum(a.invalid_count), sum(a.first_invalid_scalar_position), sum(a.first_invalid_utf8_byte_position)
  FROM audit_ascii_bench, LATERAL jis_ext.audit(words,'0208',true) a;

EXPLAIN (ANALYZE, TIMING OFF) SELECT sum(a.invalid_count), sum(a.first_invalid_scalar_position), sum(a.first_invalid_utf8_byte_position)
  FROM audit_ascii_bench, LATERAL jis_ext.audit(words,'0208',true) a;

EXPLAIN (ANALYZE, TIMING OFF) SELECT sum(a.invalid_count), sum(a.first_invalid_scalar_position), sum(a.first_invalid_utf8_byte_position)
  FROM audit_ascii_bench, LATERAL jis_ext.audit(words,'0208',true) a;

EXPLAIN (ANALYZE, TIMING OFF) SELECT sum(a.invalid_count), sum(a.first_invalid_scalar_position), sum(a.first_invalid_utf8_byte_position)
  FROM audit_ascii_bench, LATERAL jis_ext.audit(words,'0208',true) a;
