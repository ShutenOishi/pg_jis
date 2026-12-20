# SQLクックブック

以下の例は、`pg_jis`（DB版 `1.0`）を既定スキーマの `jis_ext` に導入した使い捨てのUTF-8テストDBで、上から順に試せます。まず例用のスキーマを作ります。

```sql
CREATE SCHEMA app;
```

## 承認前に固定長を検査する

```sql
SELECT jis_ext.fits_cp932('Aｶﾞ日本', 7); -- true
SELECT * FROM jis_ext.diagnose_cp932(value => '日A本', max_bytes => 4);
```

`diagnose_cp932` は `ok`、`byte_limit`、`unrepresentable` を区別し、問題の直前までのバイト数と位置を返します。上の診断例では `byte_limit`、3バイト、スカラー位置3、UTF-8バイト位置5が返ります。`diagnose_cp932` は切り詰めや空白パディングを行いません。固定長**フィールド**以外の改行・引用符・区切り文字も含むエクスポートでは、別途ファイル形式全体を検証してください。

```sql
CREATE TABLE app.contacts (
    id integer PRIMARY KEY,
    name text NOT NULL CHECK (jis_ext.fits_cp932(name, 20))
);
INSERT INTO app.contacts VALUES (101, '髙橋'), (102, '日本語');
```

## 問題のある行と文字を調べる

```sql
SELECT id, jis_ext.first_invalid(name, '0208', true) AS scalar_position
FROM app.contacts
WHERE NOT jis_ext.is_0208(name, true);

SELECT c.id, s.scalar_position, s.utf8_byte_position, s.unit
FROM app.contacts AS c
CROSS JOIN LATERAL jis_ext.scan(c.name, '0208', true, true, 10) AS s;
```

`scan` の行数上限は1入力ごとです。切り捨て前の総数が必要なら `invalid_count` を使います。配列では `audit` が行別の合否と件数・位置、`audit_summary` が全体集計を返します。巨大なテーブルを無制限に配列化せず、ID範囲などで分割します。

```sql
SELECT * FROM jis_ext.audit(ARRAY['日本語', NULL, '日😀'], '0208');
SELECT * FROM jis_ext.audit_summary(ARRAY['亜', '😀', '日😀'], '0208', 1);
```

## 値を変える前に調べる

```sql
SELECT jis_ext.keep_chars('A日😀本', '0208'); -- 日本
SELECT jis_ext.keep_chars('あ亜弌', '0208_level1'); -- 亜（第1水準漢字だけ）
SELECT jis_ext.is_valid('弌', '0208_level2');       -- true
SELECT jis_ext.drop_chars('A日😀本', '0208'); -- A😀
SELECT * FROM jis_ext.preview_replace_from_json('日😀', '0208', '{"😀":"丸"}');
```

`keep_chars` は指定集合だけを、`drop_chars` は指定集合以外だけを返します。どちらもテーブルを書き換えません。削除がデータ欠落につながらないか、元の値と並べて確認してください。プレビューは明示した候補の適合・未登録・不適合を区別します。

## 利用者のテーブルを読み込む

```sql
CREATE TABLE app.allowed_chars (token text NOT NULL);
INSERT INTO app.allowed_chars VALUES ('日本'), ('語');
CREATE TABLE app.mapping (source text NOT NULL, destination text NOT NULL);
INSERT INTO app.mapping VALUES ('髙', '高'), ('高', 'たか');

SELECT jis_ext.is_in_charset('日本', 'app.allowed_chars'::regclass, 'token');
SELECT * FROM jis_ext.diagnose_charset('日😀', 'app.allowed_chars'::regclass, 'token');

SELECT jis_ext.replace_from_table('髙橋', 'app.mapping'::regclass, 'source', 'destination');
SELECT jis_ext.degrade_from_table('髙橋', 'app.mapping'::regclass, 'source', 'destination', '0208');
```

通常テーブルの `text` / `varchar` 列だけを参照し、呼び出しロールから見える行のみを対象にします。RLSがある場合も同様です。どの関数も参照元の表は更新しません。

自作文字表は左から最長一致で照合します。変換表による置換も、明示指定しない限り元の入力を一度だけ走査して最長一致し、置換先を再適用しません。縮退では登録された置換先を検証しますが、未一致の元文字は残ります。出力全体の適合を保証したい場合は、`degrade_from_table` に `require_valid => true` を指定するか、生成結果に `is_valid` を適用してください。

## 利用者の表を監査してから使う

```sql
SELECT * FROM jis_ext.audit_charset_table('app.allowed_chars'::regclass, 'token');
SELECT * FROM jis_ext.audit_map_table('app.mapping'::regclass, 'source', 'destination', 10);
```

重複・競合・空キーなどを、適用前に確認します。返す例の上限は監査の全体集計を変えません。置換表の監査は循環も報告します。整理した行を確認するには、`prepare_charset_rows` / `prepare_map_rows` を使います。どの関数も元の表を更新しません。監査・整理結果は呼び出しロールの権限とRLSに従うため、実際に変換を行うロールで確認してください。

```sql
SELECT * FROM jis_ext.prepare_map_rows('app.mapping'::regclass, 'source', 'destination');
```

### 連鎖を明示的に許可する

```sql
SELECT jis_ext.replace_from_table('髙橋', 'app.mapping'::regclass,
                                  'source', 'destination', chain => true);
SELECT jis_ext.degrade_from_table('髙橋', 'app.mapping'::regclass,
                                  'source', 'destination', '0208', chain => true);
```

たとえば `髙 → 高` と `高 → たか` がある場合、連鎖を有効にした結果は `たか橋` になり、通常の置換では `高橋` で止まります。**置換候補の全体が次のキーに完全一致するときだけ**連鎖し、隣の文字と連結して新たなキーを作ったり、出力全体を再走査したりはしません。

入力で使わない可視ルールも含め、自己ループや循環はエラーになります。連鎖の最終出力は、置換が発生しない場合も含めて32 MiBまでです。縮退では連鎖終点の候補を検査し、未一致の原文は保持します。

## CP932の固定長フィールドに収まる接頭部分を取り出す

```sql
SELECT jis_ext.clip_cp932('日A本', max_bytes => 4);  -- 日A（CP932で3バイト）
SELECT jis_ext.encode_cp932(jis_ext.clip_cp932('日A本', 4));  -- エクスポート用のバイト列
```

これは末尾を捨てる操作です。切り詰めを許さない場合は `fits_cp932` か `diagnose_cp932` を使ってください。変換不能な文字が切り詰め位置より前にあればエラーになります。使い切ったバイト予算より後ろの文字は検査しません。CP932で1バイトずつの半角カナと濁点は、別々に保持・切り捨てられることがあります。

## 本番データは変更せず、置換で変わる値だけを見る

```sql
WITH preview AS MATERIALIZED (
  SELECT id, name AS original,
         jis_ext.replace_from_table(name, 'app.mapping'::regclass,
                                    'source', 'destination', chain => true) AS converted
  FROM app.contacts
  WHERE id >= 100 AND id < 200
)
SELECT id, original, converted, jis_ext.is_0208(converted) AS fits_0208
FROM preview
WHERE original IS DISTINCT FROM converted
ORDER BY id;
```

先に小さい範囲を試し、未一致の文字が残っていないかも確認します。呼び出すロールの権限で変換表が読まれます。`MATERIALIZED` は例のように変換結果を条件と出力の両方で使う場合に、その計算を共有します。

## 複数行をまとめて変換する

```sql
SELECT jis_ext.replace_batch_from_table(
    ARRAY['髙橋', NULL, '髙木'],
    'app.mapping'::regclass, 'source', 'destination', chain => true);
```

テーブルの複数行を配列に集める場合は、`array_agg(name ORDER BY id)` のように順番を明示してください。元のIDと結果を再結合する場合は、同じ順番のID配列か `WITH ORDINALITY` の順序番号を使い、変換結果と位置で対応させます。

## 失敗した配列要素・実際に変わる箇所を調べる

```sql
SELECT * FROM jis_ext.diagnose_charset_batch(
    ARRAY['日本', '日本😀', NULL], 'app.allowed_chars', 'token')
WHERE ok IS FALSE
ORDER BY input_index;

SELECT * FROM jis_ext.preview_replace_from_table(
    '髙橋と髙木', 'app.mapping', 'source', 'destination',
    max_matches => 10, chain => true)
ORDER BY scalar_position;
```

プレビューは元テキストの位置と置換候補を確認するためのものです。元テーブルは変わりません。全件を変換できることや、最終テキスト全体が規格範囲内であることは別途確認してください。

## CP932の固定長フィールドを連結する

フィールド幅は文字数ではなくCP932バイト数です。右側の不足分を半角スペースで埋め、各フィールドを `bytea` としてつなげます。

```sql
SELECT encode(
  jis_ext.encode_cp932_fixed('A12', 5) ||
  jis_ext.encode_cp932_fixed('日本', 8),
  'hex'
); -- 413132202093fa967b20202020
```

幅超過・変換不能はエラーです。仕様として切り詰める場合にだけ、先に `clip_cp932` を明示的に適用します。上の `encode(..., 'hex')` は内容の確認用です。ファイル生成に渡すときは、連結結果の `bytea` をドライバーから生バイトとして受け取ってください。

## CP932の固定長レコードを読み戻す

読み込み側はバイト幅の配列を渡します。2バイト符号をフィールド途中で分断する定義やレコード長の不一致は、そのままエラーになります。空白は自動では除きません。

```sql
SELECT jis_ext.decode_cp932_record(
  jis_ext.encode_cp932_fixed('A12', 5) ||
  jis_ext.encode_cp932_fixed('日本', 8),
  ARRAY[5, 8]
); -- ARRAY['A12  ', '日本    ']
```

## 固定長レコードを送る・取り込む

```sql
SELECT encode(jis_ext.encode_cp932_record(ARRAY['12','日本'], ARRAY[3,4]), 'hex');
-- 31322093fa967b
SELECT jis_ext.is_valid_cp932_record(decode('4193fa','hex'), ARRAY[1,2]); -- true
SELECT jis_ext.is_valid_cp932_record(decode('4193fa','hex'), ARRAY[2,1]); -- false
SELECT * FROM jis_ext.diagnose_cp932_record(decode('4193fa','hex'), ARRAY[2,1]);
-- invalid_codeword | 1 | 2 | 2 （「日」をフィールドの途中で分断）
SELECT jis_ext.is_canonical_cp932(decode('fa4a','hex')); -- false: 復号できるが再符号化で変わる
```

## 不適合箇所を調べて、バッチで抽出する

```sql
SELECT * FROM jis_ext.diagnose('日本😀', '0208');
-- ok=false, invalid_count=1, first_invalid_scalar_position=3, first_invalid_utf8_byte_position=7

CREATE TEMP TABLE permitted(token text);
INSERT INTO permitted VALUES ('葛'), ('東京都'), ('東京');
SELECT * FROM jis_ext.scan_charset('東京都😀', 'permitted', 'token');
-- scalar_position=4, utf8_byte_position=10, unit=😀, scalar_count=1, valid=false
SELECT jis_ext.keep_batch_in_charset(ARRAY['東京都😀','葛X',NULL], 'permitted','token');
-- {東京都,葛,NULL}
```

## 固定長の出力前診断と生バイトの確認

```sql
SELECT jis_ext.fits_cp932_record(ARRAY['日本','AB'], ARRAY[4,2]); -- true
SELECT jis_ext.fits_cp932_record(ARRAY['日本','日A'], ARRAY[4,2]); -- false
SELECT field_index, status, bytes_before
FROM jis_ext.diagnose_cp932_fields(ARRAY['日本','日A','😀',NULL], ARRAY[4,2,4,3])
ORDER BY field_index;
-- ok / byte_limit / unrepresentable / null_field
SELECT byte_position, encode(raw,'hex'), to_hex(canonical_code), status
FROM jis_ext.scan_cp932(decode('41fa4a9300','hex'));
-- 2: fa4a → 8754 (noncanonical), 4: 93 (invalid_codeword)
SELECT encode(jis_ext.canonicalize_cp932(decode('41fa4a','hex')), 'hex');
-- 418754
```

## 出荷先の文字集合に合わせる

```sql
SELECT jis_ext.matching_profiles('ABC日本', allow_ascii => true);
SELECT * FROM jis_ext.rank_invalid_units('東京都😀😀𠮟', '0208');
SELECT jis_ext.replace_invalid('東京都😀', '0208', '□'); -- 東京都□

CREATE TEMP TABLE import_map(src text, dst text);
INSERT INTO import_map VALUES ('😀','丸');
SELECT * FROM jis_ext.preview_degrade_from_table('東京😀', 'import_map','src','dst','0208');
SELECT jis_ext.degrade_from_table('東京😀', 'import_map','src','dst','0208', require_valid => true);
-- 東京丸。元の入力に規則のない範囲外文字が入っていればエラー
```

## 互換文字と元バイトを区別する

半角の「ｶﾞ」はCP932で `B6 DE` の2符号です。「ガ」と同一視しません。JIS X 0213:2004の決まった25組（例：U+304B＋U+309A）は別の話で、指定されたペアを1単位とします。書記素単位での切り詰めが必要な場合は注意してください。`clip_cp932` は濁点と直前の半角カナを必ず一緒に残す関数ではありません。

```sql
SELECT jis_ext.matching_profiles('ｶﾞ');                     -- {cp932}
SELECT encode(jis_ext.encode_cp932('ｶﾞ'), 'hex');           -- b6de
SELECT jis_ext.matching_profiles(U&'\304B\309A');            -- {0213,0213_plane1}
SELECT jis_ext.clip_cp932('ｶﾞ', 1);                        -- ｶ（濁点は独立の符号）

SELECT byte_position, encode(raw, 'hex') AS original_hex,
       to_hex(unicode_scalar) AS unicode_hex,
       to_hex(canonical_code) AS canonical_hex, status
FROM jis_ext.scan_cp932(decode('8740eeeffa40fa5cf040f9fc', 'hex'), only_issues => false)
ORDER BY byte_position;
-- original_hex | unicode_hex | canonical_hex | status
-- 8740         | 2460        | 8740          | ok            NEC特殊文字
-- eeef         | 2170        | eeef          | ok            NEC選定IBM拡張
-- fa40         | 2170        | eeef          | noncanonical  IBM拡張
-- fa5c         | 7e8a        | ed40          | noncanonical  IBM拡張
-- f040         | e000        | f040          | ok            ユーザー定義外字
-- f9fc         | e757        | f9fc          | ok            ユーザー定義外字
```

`noncanonical` は「復号可能であり、再符号化では別の符号を正準として選ぶ」ことを示します。生ファイルを元のバイト列のまま再出力するには原本の `bytea` が必要です。正準化は出力先が求める場合にだけ選択してください。

未割当、未完のリードバイト、NUL、CP932プロファイル外の単独 `80`・`A0`・`FD–FF` は `invalid_codeword` になり、`scan_cp932` はそれ以降の境界を推定しません。これらがファイルの制御部やパディングである場合は、ファイル形式に従って本文と分離し、元バイトと分離位置を保持してください。

```sql
SELECT jis_ext.is_valid_cp932_record(decode('41fa40','hex'), ARRAY[1,2]) AS valid_input,
       jis_ext.is_valid_cp932_record(decode('41fa40','hex'), ARRAY[2,1]) AS split_symbol,
       jis_ext.is_canonical_cp932(decode('41fa40','hex')) AS canonical_stream;
-- true | false | false
SELECT * FROM jis_ext.diagnose_cp932_record(decode('41fa40','hex'), ARRAY[2,1]);
-- invalid_codeword | 1 | 2 | 2
```

### 波ダッシュ・全角記号を納品先専用の表で扱う

見た目が似ても U+301C と U+FF5E、U+2212 と U+FF0D は区別します。たとえば、CP932の生バイト `8160` の復号先であるU+FF5EはCP932で直接扱えますが、U+301CはJIS X 0208／0213の判定対象であってもCP932には直接対応しません。`U+005C`（バックスラッシュ）と `U+00A5`（円記号）も同一視しません。

以下は**その納品先が承認した組だけ**のルール例です。一般的な日本語変換規則にはしません。変換前の文字と検査結果、明示ルールの版を保存しておけば、なぜ結果が変わったかを追跡できます。

```sql
CREATE TEMP TABLE vendor_symbols(src text NOT NULL, dst text NOT NULL);
INSERT INTO vendor_symbols VALUES (U&'\301C', U&'\FF5E'), (U&'\2212', U&'\FF0D');
SELECT * FROM jis_ext.audit_degrade_table('vendor_symbols','src','dst','cp932')
WHERE issue = 'summary'; -- usable = true
SELECT * FROM jis_ext.preview_degrade_from_table(U&'\301C\2212','vendor_symbols','src','dst','cp932')
ORDER BY scalar_position; -- 位置と変換前後の2行（元データは変更しない）
SELECT encode(jis_ext.encode_cp932(jis_ext.degrade_from_table(
  U&'\301C\2212','vendor_symbols','src','dst','cp932', require_valid => true)), 'hex');
-- 8160817c
```

### 許す外字・IVSを利用者の表で決める

CP932でU+E000を復号・符号化できても、納品先で何の字形かは外字フォントや別の管理表しだいです。どの外字・IVSまで許すかは、利用者の文字表で別に判定します。キーは文字列で、IVSを含む組を一つのキーにできます。

```sql
CREATE TEMP TABLE eudc_charset(token text NOT NULL);
INSERT INTO eudc_charset VALUES (U&'\E000'), (U&'\E001'), (U&'\845B\+0E0100');
SELECT jis_ext.is_in_charset(U&'\E000\845B\+0E0100','eudc_charset','token'), -- true
       jis_ext.is_in_charset(U&'\E757','eudc_charset','token');            -- false（CP932では有効）
```

`scan_charset` なら一致したトークンと外れた位置を確認できます。利用者の文字表に載ることと、CP932で符号化できることは別なので、両方が必要な場合は別々に検査します。利用者の文字表はUnicodeテキストの照合用であり、CP932の復号に独自の生バイト割当を追加するものではありません。
