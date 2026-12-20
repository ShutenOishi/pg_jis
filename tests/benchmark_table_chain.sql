-- Compare equivalent outputs from a table without exact-successor edges.
SET jit = off;
CREATE TEMP TABLE bench_chain_map (src text, dst text);
INSERT INTO bench_chain_map
SELECT 'M' || lpad(i::text, 4, '0'), 'R' || lpad(i::text, 4, '0')
FROM generate_series(1,500) AS s(i);
CREATE TEMP TABLE bench_chain_input AS
SELECT i, repeat('M' || lpad((1 + i % 500)::text, 4, '0'), 24) AS s
FROM generate_series(1,1500) AS v(i);
SELECT count(*) AS different_outputs
FROM bench_chain_input
WHERE jis_ext.replace_from_table(s,'bench_chain_map','src','dst',false)
      IS DISTINCT FROM jis_ext.replace_from_table(s,'bench_chain_map','src','dst',true);
EXPLAIN (ANALYZE, TIMING OFF) SELECT sum(octet_length(jis_ext.replace_from_table(s,'bench_chain_map','src','dst',false))) FROM bench_chain_input;
EXPLAIN (ANALYZE, TIMING OFF) SELECT sum(octet_length(jis_ext.replace_from_table(s,'bench_chain_map','src','dst',true))) FROM bench_chain_input;
EXPLAIN (ANALYZE, TIMING OFF) SELECT sum(octet_length(jis_ext.replace_from_table(s,'bench_chain_map','src','dst',false))) FROM bench_chain_input;
EXPLAIN (ANALYZE, TIMING OFF) SELECT sum(octet_length(jis_ext.replace_from_table(s,'bench_chain_map','src','dst',true))) FROM bench_chain_input;
EXPLAIN (ANALYZE, TIMING OFF) SELECT sum(octet_length(jis_ext.replace_from_table(s,'bench_chain_map','src','dst',false))) FROM bench_chain_input;
EXPLAIN (ANALYZE, TIMING OFF) SELECT sum(octet_length(jis_ext.replace_from_table(s,'bench_chain_map','src','dst',true))) FROM bench_chain_input;
