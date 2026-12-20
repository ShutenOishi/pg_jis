# pg_jis 1.0 性能ベンチマーク

PostgreSQL 19.0上で、文字集合の判定、CP932の符号化・復号・固定長処理、診断、および利用者の表を使う処理を測定したベンチマーク結果です。短文と長文、最大24万入力行、欄の境界、不正符号、圧縮・外部格納を含む31条件を対象としています。

## 測定条件

- **環境とビルド**：PostgreSQL **19.0**（`server_version_num=190000`）、UTF-8、Cロケールを使用しました。Debian Linux x86-64上で、Intel Xeon Platinum 8573Cの論理CPU 2に固定しています。コンパイラはGCC 14.2.0（Debian 14.2.0-19）で、対応するPGXSを使用した通常の `-O2` ビルドです。サニタイザとサーバーのICUは有効にしていません。
- **PostgreSQL設定と格納形式**：`jit=off`、`max_parallel_workers_per_gather=0`、`enable_memoize=off`、`work_mem=64MB`、`temp_buffers=96MB` としました。外部未圧縮条件は `STORAGE EXTERNAL`、圧縮条件はpglzの圧縮インライン格納（32,770 Bの論理長、圧縮後389 B）です。
- **計時方法**：各条件を2回ウォームアップし、12回計時しました。表の値は `EXPLAIN (ANALYZE, TIMING OFF, SUMMARY ON, FORMAT JSON)` の **Execution Time** の中央値と第1〜第3四分位（Q1〜Q3、線形補間）で、サンプル除外は行っていません。試験データの生成・統計収集・結果照合・クライアント転送は計時外とし、SQLの実行と必要なデータ読み出しを含めています。
- **結果の読み方**：数値はこの環境のウォーム状態での実測であり、別の機種・OS、冷えたキャッシュ、ネットワーク越しで同じ数値を保証するものではありません。行によって入力数と返す情報量が異なるため、変換と可否判定など異なる処理の値から単純な速度比は求められません。

## 結果

| 負荷名 | 内容 | 入力行・配列数 | 中央値 (ms) | Q1〜Q3 (ms) |
| --- | --- | ---: | ---: | ---: |
| `jis_0208_jp` | JIS X 0208 日本語168文字＋数字、全適合 | 100,000 | 107.32 | 105.94〜108.87 |
| `jis_0208_early` | JIS X 0208 先頭に不適合スカラー | 100,000 | 60.22 | 59.01〜63.13 |
| `jis_0208_ascii` | JIS X 0208 ASCII 601〜602文字、ASCII追加を許可 | 100,000 | 74.46 | 73.14〜77.44 |
| `euc_jp_reference` | PostgreSQLのEUC-JP変換（参考、判定集合は異なる） | 100,000 | 380.39 | 312.05〜424.65 |
| `short_cp932_membership` | CP932 短文、適合・不適合の混在 | 220,000 | 19.26 | 18.28〜19.95 |
| `long_0213_pairs` | JIS X 0213 登録ペアを含む長文、全適合 | 24,000 | 68.52 | 64.52〜70.96 |
| `long_0213_first_late` | JIS X 0213 長文末尾の最初の不適合位置 | 24,000 | 74.82 | 72.42〜81.01 |
| `short_cp932_encode` | CP932 日英・半角かなを含む短文を符号化 | 220,000 | 28.29 | 25.30〜29.47 |
| `short_cp932_canon` | CP932 別名の生バイトを正準化 | 240,000 | 28.91 | 26.84〜29.75 |
| `short_record_decode` | CP932 7 B・4欄を復号（有効な別名を含む） | 240,000 | 69.56 | 68.33〜72.97 |
| `fixed_encode` | CP932 短文を24 B固定幅に符号化・空白埋め | 220,000 | 17.66 | 17.24〜18.14 |
| `mixed_cp932_diag` | CP932 短文の予算6 Bと変換不能診断 | 220,000 | 155.22 | 145.91〜161.69 |
| `scan_cp932` | CP932 生バイト明細（300,000行出力） | 240,000 | 216.60 | 200.00〜244.44 |
| `scan_0213` | JIS X 0213 長文末尾の不適合明細 | 24,000 | 105.09 | 102.68〜113.73 |
| `filter_keep` | CP932範囲の文字だけ残す | 220,000 | 32.95 | 27.72〜38.55 |
| `audit_summary` | JIS X 0208 配列集計（各128文、例16件まで） | 1,300 | 7.57 | 7.28〜8.58 |
| `rank1024` | JIS X 0208 1入力につき1,025異種の不適合、上位1,000行 | 220 | 70.82 | 66.51〜74.83 |
| `table_filter_scalar` | 512語の文字表で単発抽出 | 850 | 74.63 | 73.27〜75.18 |
| `table_filter_batch` | 同じ512語と850入力を一括抽出 | 850 | 2.16 | 1.88〜2.36 |
| `table_replace_scalar` | 256規則で単発の連鎖置換 | 850 | 96.43 | 95.23〜99.41 |
| `table_replace_batch` | 同じ256規則と850入力を一括で連鎖置換 | 850 | 1.32 | 1.25〜1.44 |
| `valid_short` | CP932 7 B・4欄、全適合（有効な別名を含む） | 240,000 | 41.63 | 41.18〜46.14 |
| `mixed_short` | CP932 7 B・4欄、正常・先頭不正・末尾不正・欄分断それぞれ25% | 240,000 | 38.19 | 37.08〜39.48 |
| `length_bad_short` | CP932 7 B、指定幅との差±1 Bが各50% | 240,000 | 34.96 | 34.36〜36.83 |
| `valid_long` | CP932 1,600 B・2欄、全適合 | 16,000 | 31.73 | 30.82〜32.55 |
| `many_fields` | CP932 600 B・600欄、全適合 | 1,800 | 6.74 | 6.54〜7.48 |
| `many_fields_mismatch` | CP932 600 B・601欄、長さ不一致 | 1,800 | 2.85 | 2.76〜2.97 |
| `ext_toast_valid` | CP932 32,770 B・外部未圧縮TOAST、全適合 | 850 | 9.65 | 9.32〜10.47 |
| `ext_toast_mismatch` | CP932 32,770 B・外部未圧縮TOAST、長さ不一致 | 850 | 4.36 | 4.22〜5.38 |
| `comp_toast_valid` | CP932 32,770 B・pglz圧縮、全適合 | 850 | 8.68 | 8.55〜8.86 |
| `comp_toast_mismatch` | CP932 32,770 B・pglz圧縮、長さ不一致 | 850 | 5.20 | 5.04〜5.43 |

### 関数の使い分け

取込可否だけが必要なら `is_valid_cp932_record`、失敗位置や理由まで必要なら `diagnose_cp932_record` を使います。どちらも、有効な非正準符号と復号不能な符号を区別します。元のファイルを同じバイト列で戻す必要がある場合は、復号した値だけでなく元の `bytea` も保存してください。

同じ表を多数の入力に適用する場合は、一括処理の配列と出力の上限に収まる限りバッチ関数を利用できます。利用者の表を使う単発・一括の測定では、同じ表と入力を用い、抽出・置換結果が一致することを確認しています。

## 再現手順

1. PostgreSQL 19.0と対応する `pg_config` に対し、`make PG_CONFIG=/pg19/bin/pg_config` と `make install PG_CONFIG=/pg19/bin/pg_config` でビルド・導入します。
2. 使い捨てのUTF-8クラスタを `initdb --no-locale -E UTF8 -D "$DATA"` で作成し、所有者だけが利用できるローカル環境で起動します。Linuxではサーバーとベンチマーク実行を同じ空き論理CPUへ `taskset` で固定できます（実測ではCPU 2を使用しました）。接続後、`SHOW server_version_num` が `190000` であることを確認します。
3. 下のSQLを `pg-jis-bench.sql` として保存し、使い捨てサーバーへ接続する設定で `psql -X -v ON_ERROR_STOP=1 -d postgres -f pg-jis-bench.sql` を実行します。表の値は単一ユーザーモードでの測定結果ですが、この再現手順では同じ負荷と実行計時を通常のローカルセッションで行います。実行時間は実行順やバックグラウンド処理によって変動します。一時テーブルが不要になったら接続を終了し、専用クラスタを停止してください。

<details>
<summary>31条件を生成して計時するSQL</summary>

```sql
\set ON_ERROR_STOP on
CREATE EXTENSION IF NOT EXISTS pg_jis;
SET timezone='Asia/Tokyo'; SET jit=off; SET max_parallel_workers_per_gather=0; SET enable_memoize=off; SET work_mem='64MB'; SET temp_buffers='96MB';
CREATE TEMP TABLE jis_text AS SELECT n,
  repeat('日本語の文字列',24)||(n%100)::text AS valid_text,
  '😀'||repeat('日本語の文字列',24) AS early_failure,
  repeat('abcdefghij',60)||(n%100)::text AS ascii_text
  FROM generate_series(1,100000) g(n);
CREATE TEMP TABLE short_text AS SELECT n,
 '日AｶﾞⅠ'||(n%100)::text AS good,
 CASE WHEN n%4=0 THEN '日AｶﾞⅠ'||(n%100)::text
      WHEN n%4=1 THEN '😀日AｶﾞⅠ'||(n%100)::text
      WHEN n%4=2 THEN '日AｶﾞⅠ'||(n%100)::text||'😀'
      ELSE '日A𠮟'||(n%100)::text||U&'か\309A' END AS mixed
 FROM generate_series(1,220000) g(n);
CREATE TEMP TABLE long_text AS SELECT n,
 repeat('日本語A'||U&'か\309A'||'𠮟',64)||(n%100)::text AS good,
 repeat('日本語A'||U&'か\309A'||'𠮟',64)||(n%100)::text||'😀' AS fail_end
 FROM generate_series(1,24000) g(n);
CREATE TEMP TABLE raw_rec AS SELECT n,
   decode('4193fafa4ab120','hex') as good, -- ASCII, Japan, noncanonical Roman numeral, halfwidth, space
   CASE n%4 WHEN 0 THEN decode('4193fafa4ab120','hex') WHEN 1 THEN decode('0093fafa4ab120','hex')
     WHEN 2 THEN decode('4193fafa4ab100','hex') ELSE decode('4193fafa4ab120','hex') END AS x,
   CASE n%4 WHEN 3 THEN ARRAY[2,1,2,2] ELSE ARRAY[1,2,2,2] END AS widths,
   ARRAY[1,2,2,2] AS matched,
   ARRAY[CASE WHEN n%2=0 THEN 6 ELSE 8 END] AS mismatch
 FROM generate_series(1,240000) g(n);
CREATE TEMP TABLE large_rec AS SELECT n, decode(repeat('4193fafa4a',320),'hex') AS good,
  ARRAY[800,800] AS widths
 FROM generate_series(1,16000) g(n);
CREATE TEMP TABLE many_struct AS SELECT n,decode(repeat('4120',300),'hex') AS raw,
  array_fill(1,ARRAY[600]) AS widths, array_fill(1,ARRAY[601]) AS mismatch
 FROM generate_series(1,1800) g(n);
CREATE TEMP TABLE t_ext(n int, raw bytea, matched int[], longer int[]);
ALTER TABLE t_ext ALTER COLUMN raw SET STORAGE EXTERNAL;
CREATE TEMP TABLE t_comp (LIKE t_ext);
ALTER TABLE t_comp ALTER COLUMN raw SET STORAGE EXTENDED;
INSERT INTO t_ext SELECT n,convert_to(repeat('A',32768)||lpad((n%100)::text,2,'0'),'UTF8'),ARRAY[32770],ARRAY[32771] FROM generate_series(1,850) g(n);
INSERT INTO t_comp SELECT * FROM t_ext;
CREATE TEMP TABLE batches AS SELECT n, ARRAY(SELECT '日本語'||(x%10)::text||CASE WHEN (x+n)%3=1 THEN '😀' ELSE '' END FROM generate_series(1,128) g(x)) AS vals
 FROM generate_series(1,1300) g(n);
CREATE TEMP TABLE tokens(token text);
INSERT INTO tokens VALUES ('日本'),('日本語'),('日'),('A');
INSERT INTO tokens SELECT '棚'||n::text FROM generate_series(1,508) x(n);
CREATE TEMP TABLE map(src text, dst text);
INSERT INTO map VALUES ('日本','日'), ('日','丸'),('😀',''),('語','字');
INSERT INTO map SELECT '棚'||n::text, '日' FROM generate_series(1,252) x(n);
CREATE TEMP TABLE map_inputs AS SELECT n, repeat('日本語😀A',12)||(n%100)::text AS t FROM generate_series(1,850) g(n);
CREATE TEMP TABLE ranked AS SELECT n,
  (SELECT string_agg(chr(57344+u),'') FROM generate_series(0,1023) x(u)) || '日😀' AS val FROM generate_series(1,220) g(n);
ANALYZE jis_text,short_text,long_text,raw_rec,large_rec,many_struct,t_ext,t_comp,batches,tokens,map,map_inputs,ranked;
CREATE FUNCTION pg_temp.measure(q text) RETURNS float8 LANGUAGE plpgsql AS $measure$
DECLARE plan json;
BEGIN
  EXECUTE 'EXPLAIN (ANALYZE, TIMING OFF, SUMMARY ON, FORMAT JSON) '||q INTO plan;
  RETURN (plan->0->>'Execution Time')::float8;
END
$measure$;

CREATE TEMP TABLE workload (n int PRIMARY KEY, label text, query text);
INSERT INTO workload VALUES
  (1, 'jis_0208_jp', $query$SELECT count(*) FROM (SELECT n,jis_ext.is_0208(valid_text,true) AS v FROM jis_text) x WHERE v$query$),
  (2, 'jis_0208_early', $query$SELECT count(*) FROM (SELECT n,jis_ext.is_0208(early_failure,true) AS v FROM jis_text) x WHERE v$query$),
  (3, 'jis_0208_ascii', $query$SELECT count(*) FROM (SELECT n,jis_ext.is_0208(ascii_text,true) AS v FROM jis_text) x WHERE v$query$),
  (4, 'euc_jp_reference', $query$SELECT count(*) FROM (SELECT n,octet_length(convert_to(valid_text,'EUC_JP'))>=0 AS v FROM jis_text) x WHERE v$query$),
  (5, 'short_cp932_membership', $query$SELECT count(*) FILTER (WHERE v) FROM (SELECT n,jis_ext.is_cp932(mixed) AS v FROM short_text) x$query$),
  (6, 'long_0213_pairs', $query$SELECT count(*) FILTER (WHERE v) FROM (SELECT n,jis_ext.is_0213(good,true) AS v FROM long_text) x$query$),
  (7, 'long_0213_first_late', $query$SELECT n,jis_ext.first_invalid(fail_end,'0213',true) AS v FROM long_text$query$),
  (8, 'short_cp932_encode', $query$SELECT n,encode(jis_ext.encode_cp932(good),'hex') AS v FROM short_text$query$),
  (9, 'short_cp932_canon', $query$SELECT n,encode(jis_ext.canonicalize_cp932(good),'hex') AS v FROM raw_rec$query$),
  (10, 'short_record_decode', $query$SELECT n,jis_ext.decode_cp932_record(good,matched) AS v FROM raw_rec$query$),
  (11, 'fixed_encode', $query$SELECT n,jis_ext.encode_cp932_fixed(good,24) AS v FROM short_text$query$),
  (12, 'mixed_cp932_diag', $query$SELECT n,jis_ext.diagnose_cp932(mixed,6) AS v FROM short_text$query$),
  (13, 'scan_cp932', $query$SELECT g.n,s.* FROM raw_rec g CROSS JOIN LATERAL jis_ext.scan_cp932(g.x,true,3) s$query$),
  (14, 'scan_0213', $query$SELECT g.n,s.* FROM long_text g CROSS JOIN LATERAL jis_ext.scan(g.fail_end,'0213',true,true,3) s$query$),
  (15, 'filter_keep', $query$SELECT n,jis_ext.keep_chars(mixed,'cp932') AS v FROM short_text$query$),
  (16, 'audit_summary', $query$SELECT n,jis_ext.audit_summary(vals,'0208',16,true) AS v FROM batches$query$),
  (17, 'rank1024', $query$SELECT g.n,r.* FROM ranked g CROSS JOIN LATERAL jis_ext.rank_invalid_units(g.val,'0208',1000) r$query$),
  (18, 'table_filter_scalar', $query$SELECT n,jis_ext.keep_chars_in_charset(t,'tokens','token') AS v FROM map_inputs$query$),
  (19, 'table_filter_batch', $query$SELECT 0 AS n,jis_ext.keep_batch_in_charset(array_agg(t ORDER BY n),'tokens','token') AS v FROM map_inputs$query$),
  (20, 'table_replace_scalar', $query$SELECT n,jis_ext.replace_from_table(t,'map','src','dst',true) AS v FROM map_inputs$query$),
  (21, 'table_replace_batch', $query$SELECT 0 AS n,jis_ext.replace_batch_from_table(array_agg(t ORDER BY n),'map','src','dst',true) AS v FROM map_inputs$query$),
  (22, 'valid_short', $query$SELECT count(*) FILTER (WHERE v) FROM (SELECT n, jis_ext.is_valid_cp932_record(good,matched) AS v FROM raw_rec) x$query$),
  (23, 'mixed_short', $query$SELECT count(*) FILTER (WHERE v) FROM (SELECT n, jis_ext.is_valid_cp932_record(x,widths) AS v FROM raw_rec) x$query$),
  (24, 'length_bad_short', $query$SELECT count(*) FILTER (WHERE v) FROM (SELECT n, jis_ext.is_valid_cp932_record(good,mismatch) AS v FROM raw_rec) x$query$),
  (25, 'valid_long', $query$SELECT count(*) FILTER (WHERE v) FROM (SELECT n, jis_ext.is_valid_cp932_record(good,widths) AS v FROM large_rec) x$query$),
  (26, 'many_fields', $query$SELECT count(*) FILTER (WHERE v) FROM (SELECT n, jis_ext.is_valid_cp932_record(raw,widths) AS v FROM many_struct) x$query$),
  (27, 'many_fields_mismatch', $query$SELECT count(*) FILTER (WHERE v) FROM (SELECT n, jis_ext.is_valid_cp932_record(raw,mismatch) AS v FROM many_struct) x$query$),
  (28, 'ext_toast_valid', $query$SELECT count(*) FILTER (WHERE v) FROM (SELECT n, jis_ext.is_valid_cp932_record(raw,matched) AS v FROM t_ext) x$query$),
  (29, 'ext_toast_mismatch', $query$SELECT count(*) FILTER (WHERE v) FROM (SELECT n, jis_ext.is_valid_cp932_record(raw,longer) AS v FROM t_ext) x$query$),
  (30, 'comp_toast_valid', $query$SELECT count(*) FILTER (WHERE v) FROM (SELECT n, jis_ext.is_valid_cp932_record(raw,matched) AS v FROM t_comp) x$query$),
  (31, 'comp_toast_mismatch', $query$SELECT count(*) FILTER (WHERE v) FROM (SELECT n, jis_ext.is_valid_cp932_record(raw,longer) AS v FROM t_comp) x$query$);

CREATE TEMP TABLE sample (n int, sample_no int, elapsed_ms double precision);
DO $benchmark$
DECLARE
  bench record;
  i integer;
  ms double precision;
BEGIN
  FOR bench IN SELECT * FROM workload ORDER BY n LOOP
    FOR i IN 1..14 LOOP
      ms := pg_temp.measure(bench.query);
      IF i > 2 THEN INSERT INTO sample VALUES (bench.n, i - 2, ms); END IF;
    END LOOP;
  END LOOP;
END
$benchmark$;
SELECT w.label, count(*) AS samples,
       round((percentile_cont(0.50) WITHIN GROUP (ORDER BY s.elapsed_ms))::numeric, 2) AS median_ms,
       round((percentile_cont(0.25) WITHIN GROUP (ORDER BY s.elapsed_ms))::numeric, 2) AS q1_ms,
       round((percentile_cont(0.75) WITHIN GROUP (ORDER BY s.elapsed_ms))::numeric, 2) AS q3_ms
FROM workload w JOIN sample s USING (n)
GROUP BY w.n, w.label ORDER BY w.n;
```

</details>
