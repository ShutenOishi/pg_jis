# SQL関数一覧

例ではすべて `jis_ext.` で修飾します。表中の大かっこは既定値のある省略可能な引数です。引数・戻り列・境界条件をまとめた[SQL契約表](sql-contract.md)と、[JISのUnicode対応](profiles.md#jisのunicode対応とglibcとの差)も参照してください。

- `is_*` / `fits_*` は合否、`diagnose_*` は原因と位置、`scan` 系は単位明細、`audit*` は配列や利用者の表の点検を返します。
- 位置列は `scalar_position` と `utf8_byte_position`、最初の不適合位置は `first_invalid_scalar_position` と `first_invalid_utf8_byte_position` で表します。いずれも元の入力に対する1始まりであり、配列の `input_index` は元の配列添字を保持します。
- `first_invalid` と `first_invalid_cp932` は不適合がない場合に0を返します。`audit` の適合行も位置は0であり、配列のNULL要素の行は添字以外がNULLです。`diagnose`、`diagnose_charset`、`diagnose_charset_batch` およびCP932の診断関数で該当位置がない場合はNULLを返します。
- SQL引数自体がNULLのときは、単一値および単一recordの関数はNULLを返し、行セット関数を `FROM` で呼び出すと0行を返します。配列の要素がNULLの場合の扱いは関数ごとの規則に従います。
- 行セットの説明にある「左から」「先頭」「頻度順」は関数が処理・出力する順序です。SQLクエリの結果順を保証するには `ORDER BY` を明示してください。監査の要約行は `issue = 'summary'` で選択します。

## 判定と位置

| 関数 | 用途 |
| --- | --- |
| `is_valid(text, target [, allow_ascii])` | 指定した文字集合に対する文字列全体の合否を判定します。 |
| `is_0208(text [, allow_ascii])` | 文字列全体がJIS X 0208の文字集合に属するかを判定します。 |
| `is_0213(text [, allow_ascii])` | 文字列全体がJIS X 0213:2004の文字集合に属するかを判定します。 |
| `is_cp932(text)` | 文字列全体がCP932で表現可能かを判定します。 |
| `first_invalid(text, target [, allow_ascii])` | 最初の不適合スカラー位置を返します。すべて適合する場合は0を返します。 |
| `diagnose(text, target [, allow_ascii])` | 1回の走査で合否、不適合数、最初の不適合のスカラー位置とUTF-8バイト位置を返します。不適合がない場合、位置はNULLです。 |
| `invalid_count(text, target [, allow_ascii])` | 指定した文字集合に属さない不適合単位の数を返します。 |
| `scan(text, target [, allow_ascii [, only_invalid [, max_rows]]])` | 各単位と位置、所属ビット、合否を一覧で返します。既定では不適合のみ最大1,000件を返します。JISプロファイルは既定でASCIIを許容せず、CP932は常にASCIIを許容します。 |
| `matching_profiles(text [, allow_ascii])` | 文字列全体が適合するプロファイルを、固定順の `text[]` で返します。 |
| `rank_invalid_units(text, target [, max_rows, allow_ascii])` | 範囲外の単位ごとに出現数と最初の位置を集計します。頻度が高い順、同数なら先に出た順に出力します。 |
| `unit_mask(text)` | 単一スカラーまたは登録済みのJIS X 0213ペアの所属ビットマスクを返します。 |
| `inspect_unit(text)` | 単一スカラーまたは登録済みペアのUnicodeスカラー値、所属ビット、JIS X 0208水準・0213面、正準CP932コードを返します。 |

`inspect_unit` の `jis0208_level` は非漢字が `0`、第1水準が `1`、第2水準が `2`、非所属が `-1` です。`jis0213_plane` は1面が `1`、2面が `2`、非所属が `0` です。`cp932_code` は正準符号の整数であり、CP932にない単一スカラーやJISの2スカラーペアではNULLを返します。

`matching_profiles` は空文字なら全プロファイルを、どれにも適合しない入力なら空配列を返します。既定ではJISのASCII拡張を使いません。判定は文字列全体に対して行い、2スカラーの組はJIS X 0213に限り一単位として扱います。結果の配列順は `0208`、`0208_nonkanji`、`0208_level1`、`0208_level2`、`0213`、`0213_plane1`、`0213_plane2`、`cp932` です。

`rank_invalid_units` はバイト列が同一の単位を集計します。文字の大小、正規化、照合順序による同一視は行いません。位置は1始まりです。既定は上位100件で0〜10,000件を指定でき、上限0を指定すると集計を行わず空結果を返します。上限1以上では、不適合が65,536種類を超えるとエラー（`54000`）になります。結果の順序を保証したい場合は `ORDER BY occurrences DESC, first_scalar_position` を明示してください。

`unit_mask` は1スカラーまたは登録されたJIS X 0213の1組を受け取ります。空文字や登録ペアでない複数スカラーはエラー（`22023`）となり、どの集合にも属さない1スカラーは `0` を返します。ビットの割当は、0208非漢字 = 1、第1水準 = 2、第2水準 = 16、0213の1面 = 4、2面 = 8、CP932 = 32です。

## CP932と固定長

CP932の全関数で[同じ符号範囲と正準化規則](profiles.md#cp932のバイト範囲と正準性)を使います。非正準でも復号可能な符号は厳密な復号やレコード診断で正常とし、正準性は別に判定します。診断位置は元のUTF-8またはCP932のバイト列に対する位置です。

| 関数 | 用途 |
| --- | --- |
| `octet_length_cp932(text)` | CP932に変換したときのバイト数を返します。変換不能な文字がある場合はエラーになります。 |
| `fits_cp932(text, bigint)` | CP932で表現可能であり、かつ指定バイト数に収まるかを判定します。 |
| `clip_cp932(text, bigint)` | CP932で指定バイト数に収まる先頭部分を、符号の途中で切らずにUTF-8のまま返します。 |
| `diagnose_cp932(text, bigint)` | CP932での表現不能・バイト上限超過・適合を区別し、問題のある位置を返します。 |
| `encode_cp932(text)` | 文字を置換せず、UTF-8テキストを厳密にCP932の `bytea` へ符号化します。 |
| `decode_cp932(bytea)` | 文字を置換せず、CP932の `bytea` を厳密にUTF-8テキストへ復号します。 |
| `encode_cp932_fixed(text, field_bytes)` | UTF-8テキストをCP932へ厳密に符号化し、指定バイト数まで右側を半角スペースで埋めた `bytea` を返します。 |
| `encode_cp932_record(text[], integer[])` | 各フィールドをCP932へ厳密に符号化して半角スペースで指定幅まで埋め、連結した1レコードの `bytea` を返します。 |
| `is_valid_cp932_record(bytea, integer[])` | 復号結果や診断明細を作らず、固定長CP932レコードの全体長と各欄の符号境界が有効かを判定します。 |
| `diagnose_cp932_record(bytea, integer[])` | 固定長CP932レコードの長さ不一致や不正符号を検査し、状態と位置を返します。 |
| `is_canonical_cp932(bytea)` | 厳密な復号と再符号化で元のバイト列に完全に戻るかを判定します。不正な符号やNULもfalseです。 |
| `decode_cp932_record(bytea, field_widths)` | バイト幅の配列で固定長CP932レコードを分割し、元の配列添字を保って各フィールドを厳密に復号します。 |
| `fits_cp932_record(text[], integer[])` | 出力バイト列や診断明細を作らず、全フィールドを指定幅の固定長CP932として書き出せるかを判定します。 |
| `diagnose_cp932_fields(text[], integer[])` | 固定長レコードの書き出し前に全フィールドを点検し、状態・原因・位置を1欄ずつ返します。 |
| `scan_cp932(bytea [, only_issues, max_rows])` | 生CP932バイト列の位置、実バイト、復号スカラー、正準CP932コード、状態を列挙します。 |
| `canonicalize_cp932(bytea)` | 復号後の意味を変えず、復号可能な非正準CP932符号だけを正準符号へ書き換えます。 |
| `first_invalid_cp932(bytea)` | 生CP932バイト列で最初の不正バイト位置を返します。すべて有効な場合は0を返します。 |

### 単一値の符号化・切り詰め・診断

`encode_cp932_fixed` はフィールド幅をバイト数で指定します（0〜32 MiB）。変換できない文字は `22P05`、幅を超える場合は `22001` のエラーになります。先に見つかった不適合で停止し、幅にちょうど収まった時点で残りの入力を無視することはありません。自動では切り詰めず、右側の埋め文字には常に半角スペース（`0x20`）を使います。複数フィールドは `bytea` のまま `||` で連結できます。

切り詰めを実行するには `clip_cp932`、元の文字列が収まらない理由を調べるには `diagnose_cp932` を使います。`diagnose_cp932` は先頭から最初の問題を返します。残り予算が0でも、その位置の文字が変換不能であれば `unrepresentable` を返します。

`clip_cp932` は1文字のCP932符号の途中では切りませんが、書記素（例：半角カナ＋濁点）を常に一緒に保持するわけではありません。予算が0の場合は空文字を返します。予算を使い切った後の変換不能文字は結果の接頭部に含めません。文字列全体の適合判定には `fits_cp932` または `diagnose_cp932` を使ってください。

### 生バイトの検査と正準化

`scan_cp932` は既定で `noncanonical`（正準と異なる符号）と `invalid_codeword` の明細だけを返します。`only_issues => false` を指定すると正常な符号（`ok`）も返します。バイト位置は1始まり、最大行数は0〜10,000（既定1,000）です。不正符号では開始バイトだけを提示して停止し、後続の境界を推定しません。`canonical_code` は整数のため、16進表示には `to_hex(canonical_code)` を使えます。

`canonicalize_cp932` は不正なバイトを置換せずエラーにします。元のバイト列を完全に保存する必要がある場合は、原本の `bytea` も保存してください。

### 固定長レコードの取り込みと診断

取り込みの合否だけを確認するには `is_valid_cp932_record(value bytea, field_widths integer[]) → boolean` を使います。診断明細や復号後の文字列を作成せず、幅の合計と入力バイト長が一致し、各フィールドが独立して厳密に復号可能であれば `true` を返します。

- どちらかの引数全体が `NULL` の場合は `NULL` を返します。空の幅配列、または幅がすべて0の場合は空の `bytea` が適合します。幅0は空欄を表し、配列の下限は問いません。
- 短すぎる入力、長すぎる入力、フィールド境界をまたぐ2バイト符号、NUL、不正符号は `false` になります。複数のバイト列で同じ文字を表す復号可能な非正準符号（例：`FA4A`）は受け入れます。
- 幅配列は空配列または一次元配列です。負の幅・NULL要素・多次元配列は `22023`、入力または幅合計が32 MiBを超える場合や幅が10,000要素を超える場合は `54000` のエラーになります。上限値それ自体は使用できます。上限とレイアウトの検査はデータの合否より先に行い、複数の違反が同時にある場合の優先順位は保証しません。
- 不適合の理由や位置が必要な場合は `diagnose_cp932_record`、バイト列の正準性を確認する場合は `is_canonical_cp932` を使います。

`decode_cp932_record` の幅には、空配列またはNULLを含まない一次元 `integer[]` を指定します。幅の合計は入力バイト長と一致する必要があり、幅0の欄は空文字として復号されます。CP932の符号がフィールド境界をまたぐ場合はエラーになり、フィールド添字と元レコード内のバイト位置を報告します。末尾の半角スペースも入力どおりに保持します。レコード入力と幅合計の上限はそれぞれ32 MiB、最大1万フィールドです。レイアウト不備や幅合計の不一致は `22023`、上限超過は `54000`、各フィールドの不正符号は `22021` です。

`diagnose_cp932_record` は幅合計の不一致や不正符号を結果列として返します。レイアウトエラーは `22023`、入力・幅合計・欄数の上限超過は `54000` です。戻り列は `status, field_index, field_byte_position, record_byte_position` です。長さを先に検査し、不足は `short_record`（最初に必要なバイト位置）、超過は `long_record`（最初に余るバイト位置、フィールドはNULL）、長さ一致時の不正符号は `invalid_codeword` を返します。位置は1始まり、フィールド添字は幅配列の添字を引き継ぎます。`ok` の場合、位置列はすべてNULLです。

### 固定長レコードの書き出しと事前診断

出力側の `encode_cp932_record`、`fits_cp932_record`、`diagnose_cp932_fields` は、幅合計32 MiB・最大1万欄の上限に加え、ヘッダー等を含む非圧縮の値配列を100,823,424バイトまでに制限します。いずれの上限を超えても `54000` のエラーになります。`encode_cp932_record` では値配列と幅配列の添字を一致させてください。NULLフィールドはエラーになるため、空白欄には空文字を使います。

`fits_cp932_record` は `encode_cp932_record` と同じ幅・配列の条件を使い、幅超過・変換不能・NULLの欄が見つかった時点で `false` を返します。空欄にする場合はNULLではなく空文字を使ってください。両方が空配列なら `true`、引数自体がNULLならNULLを返し、不正なレイアウトはエラーになります。不適合の理由が必要な場合は `diagnose_cp932_fields` を使います。

`diagnose_cp932_fields` は元の配列添字と幅を保持し、`ok`、`byte_limit`、`unrepresentable`、`null_field` のいずれかを返します。`bytes_before` は問題箇所までのCP932バイト数（`ok` の場合はパディング前の総バイト数、NULL欄ではNULL）です。両方の位置列も、`ok` と `null_field` ではNULLです。配列の形や幅指定が不正な場合はエラーになり、データ自体の変換は行いません。

### 互換入力の判断順

1. **どの文字集合に属するか**：`inspect_unit` は文字のUnicode値と所属、CP932の正準コードを返します。 `matching_profiles` は**文字列全体**が収まるプロファイルの一覧です。文字ごとに別のプロファイルへ適合するだけでは、全体の合格になりません。 `allow_ascii => true` はNUL以外のASCII制御文字も追加するため、「印字可能ASCIIだけ」の指定には使えません。
2. **実際にどの符号で来たか**：CP932の生バイトを `scan_cp932(…, only_issues => false)` に渡します。 `raw`、`unicode_scalar`、`canonical_code` を別々に見ます。たとえば `FA40` は `EEEF` と同じU+2170へ復号可能で、`noncanonical` は `invalid_codeword` ではありません。Unicodeだけの `inspect_unit` から元の符号を推定できません。
3. **どの規則を適用したか**：`preview_replace_from_table` / `preview_degrade_from_table` で位置と変換前後を記録してから、必要な箇所だけ明示的に適用します。最終結果まで出力先で使えることを要求するなら `require_valid => true`。IVS・半角濁点・合成／分解済みのかなは自動で等価にはなりません。利用者の表はUnicodeの文字列を扱うもので、CP932コーデックに独自のバイト割当を追加するものではありません。
4. **固定長で保存できるか**：受入判定の `is_valid_cp932_record(bytea, …)`、受入診断の `diagnose_cp932_record`、書出し判定・診断の `fits_cp932_record(text[], …)`／`diagnose_cp932_fields` はそれぞれ用途が異なります。バイト列全体が正準でもフィールドで符号が割れれば受入に失敗します。空白埋め（0x20）とNUL終端・独自パディングは別形式です。NUL等を含む原本は `bytea` で保存し、レイアウトに従ってペイロードを切り出してから検査します。プロファイル外の単独 `80`・`A0`・`FD–FF` も暗黙には補正しません。

[用途別の実例](cookbook.md#互換文字と元バイトを区別する)を参照してください。

## 一括監査・フィルター・置換

| 関数 | 用途 |
| --- | --- |
| `audit(text[], target [, allow_ascii])` | 配列の各要素について合否、不適合数、最初の不適合位置を返します。 |
| `audit_summary(text[], target [, example_limit, allow_ascii])` | 配列全体の不適合を集計し、例の添字一覧を返します。例の既定上限は10件です。 |
| `keep_chars(text, target [, allow_ascii])` | 指定した文字集合に適合する単位だけを残して返します。 |
| `drop_chars(text, target [, allow_ascii])` | 指定した文字集合に適合する単位を取り除いて返します。 |
| `replace_invalid(text, target, replacement [, allow_ascii])` | 範囲外の単位だけを明示した代替テキストに置換します。空文字を指定すると除去します。 |
| `preview_replace_from_json(text, target, jsonb [, allow_ascii [, max_rows]])` | 元データを変更せず、JSONで明示した置換候補の適用結果をプレビューします。既定は最大1,000件です。 |
| `is_in_charset(text, regclass, name)` | 利用者の文字表に登録したトークンだけで文字列全体が構成されているかを判定します。 |
| `diagnose_charset(text, regclass, name)` | 利用者の文字表に対する合否、不適合数、最初の不適合位置を返します。 |
| `keep_chars_in_charset(text, regclass, name)` | 自作文字表で最長一致したトークンだけを残して返します。 |
| `drop_chars_in_charset(text, regclass, name)` | 自作文字表で最長一致したトークンを取り除いて返します。 |
| `audit_charset_table(regclass, name [, example_limit])` | 利用者の文字表にある欠陥や重複を検査し、要約行を含めて報告します。 |
| `audit_map_table(regclass, name, name [, example_limit])` | 利用者の変換表にある競合・不正値・循環などを検査し、要約行を含めて報告します。 |
| `audit_degrade_table(regclass, name, name, target [, allow_ascii, chain, example_limit])` | 縮退表の置換先（連鎖時は終点）が指定範囲内かをルールごとに検査し、範囲外の最初のスカラー位置を報告します。 |
| `prepare_charset_rows(regclass, name)` | 利用者の文字表を検証・重複除去し、後続処理に使えるトークン行セットを返します。 |
| `prepare_map_rows(regclass, name, name)` | 利用者の変換表を検証・重複除去し、後続処理に使える置換ルール行セットを返します。 |
| `replace_from_table(text, regclass, name, name [, chain])` | 利用者の変換表に従って置換します。未一致の部分はそのまま残ります。 |
| `degrade_from_table(text, regclass, name, name, target [, allow_ascii, chain, require_valid])` | 置換先が指定した文字集合内であることを検査したうえで置換します。 |

### 一括監査・抽出・JSONプレビュー・範囲外置換

`audit_summary` はNULL要素を `null_rows` に数え、不適合には含めません。NULL要素だけの配列では `ok=true` を返します。`example_limit=0` を指定しても集計自体は実行し、例の添字配列だけを空にします。

`keep_chars` と `drop_chars` は元の入力を単位に分けて抽出します。取り除いた部分の両側が連結されても再判定は行いません。

`preview_replace_from_json` は、隣接する単独スカラーの少なくとも片方が不適合であれば、対応する明示的な2スカラーキーを優先します。JIS X 0213の既存ペアを分断せず、置換先の適合性は候補単独で検査します。結果全文の生成や再検査は行いません。`{"😀":""}` のように空文字を指定すると削除として `mapped` と空文字を返します。`null` は置換先に指定できません。

`replace_invalid` は、指定した代替テキスト（UTF-8で最大4,096バイト）が対象範囲内であることを検査したうえで、各範囲外単位を正規化せずに置換します。空文字を指定すると削除になります。出力が変わる場合の上限は32 MiBです。JIS X 0213では、前後の連結によって組が変わる場合も含めて最終結果の適合性を確認します。

`target` には規格全体だけでなく、0208の非漢字・第1／第2水準、0213の1面・2面も指定できます。詳細は[指定値の一覧](profiles.md)を、具体的な使い方は [SQLクックブック](cookbook.md) を参照してください。

### 利用者の表を使う関数の共通条件

参照元として指定できるのは通常テーブルであり、対象列には実行ロールの `SELECT` 権限が必要です。ビュー・外部表・パーティション親は指定できず、通常テーブルの継承先は参照しません。上限は、置換表が可視行10万件・キーと値の合計8 MiBまで、自作文字表が可視行10万件・1キー256バイト・全キー合計8 MiBまでで、照合用トライにも上限があります。

置換・縮退ともに、連鎖を有効にする場合だけ `chain => true` を明示します。`allow_ascii` と `chain` は独立した名前付き引数です。連鎖時は最終出力に32 MiBの上限があります。単発の連鎖なし置換にはこの独自上限はなく、PostgreSQLの値・メモリ制限が適用されます。

`degrade_from_table` と `degrade_batch_from_table` では、`require_valid => true` を指定すると未一致部分も含めて**変換後の出力全体**を検査します。範囲外が残っていればエラー（`22023`）となり、出力の先頭違反スカラー位置（配列では元の添字も）を報告します。既定は `false` であり、未一致部分はそのまま返します。

`audit_degrade_table` は実行時と同じ範囲を検査します。既定では各行の置換先を、`chain => true` では確定できる連鎖終点を評価し、循環も報告します。`out_of_range` 行の `source_key` は対象の元キー、`replacement` は評価した置換先です。先頭の `summary` 行は例の上限に関係なく、問題の総グループ数と利用可否を返します。キー競合で確定できない経路は範囲判定を行わず、競合の原因を報告します。表の問題と不正な `target` が両方ある場合にどちらのエラーが先になるかは、実行関数と監査関数で共通とは限りません。

`audit_map_table` と `prepare_map_rows` は連鎖適合性も検査するため、連鎖なしの置換で通る自己置換でも不適格になります。`audit_charset_table` と `prepare_charset_rows` はNULLおよび空キーを欠陥として扱います（照合・抽出関数はそのトークンを照合に使いません）。`prepare_charset_rows` が生成する順序はUTF-8バイト順のため、呼び出し側の `SELECT` でもその順序が必要な場合は `ORDER BY source_key COLLATE "C"` を指定してください。

### 複数文字と異体字・結合文字

置換元・置換先はどちらも UTF-8 の文字列です。漢字やかなを複数並べた語句、異体字セレクタ付きの列（IVS/SVS）、結合文字を含む列を登録できます。置換元は空でない **256 バイト以下**、置換先は **4,096 バイト以下**です。空の置換先は削除になります。

入力を Unicode スカラーの境界から照合し、同じ位置で複数のキーが一致したら最長のキーを採用します。正規化はしません。`が`（U+304C）と `か` + U+3099 は別のキーです。書記素境界は保証しないため、たとえば基底文字 `葛` だけの規則は、完全一致する長いキーがない限り `葛` + VS17 の基底部分にも当たり、セレクタが残ります。セレクタも含めて変えるには列全体をキーに登録してください。

```sql
CREATE TEMP TABLE variant_map(src text, dst text);
INSERT INTO variant_map VALUES
  (U&'葛\+0E0100', U&'崎\FE00'),
  (U&'崎\FE00', '東京');

SELECT jis_ext.replace_from_table(U&'葛\+0E0100', 'variant_map', 'src', 'dst');
-- U&'崎\FE00'
SELECT jis_ext.degrade_from_table(
  U&'葛\+0E0100', 'variant_map', 'src', 'dst', '0208', chain => true);
-- 東京
```

連鎖の次のキーは置換先の**文字列全体**との完全一致でのみ決まります。置換先の一部や、隣接する入力との境界をつないで再照合しません。連鎖縮退では中間値ではなく終点を指定範囲で検査します。照合・整形ともスカラー列の正規化は行いません。

### 変換表の一括適用

| 関数 | 用途 |
| --- | --- |
| `replace_batch_from_table(text[], regclass, name, name [, chain])` | 同じ変換表を一度だけ読み込み、配列の各要素へ順序とNULL要素を保って適用します。 |
| `degrade_batch_from_table(text[], regclass, name, name, target [, allow_ascii, chain, require_valid])` | 同じ縮退表を一度だけ読み込み、置換先を指定範囲で検査して配列の各要素へ適用します。 |

一次元の `text[]` または空配列を受け取り、順序・元の添字・NULL要素を保った `text[]` を返します。空配列でも変換表の権限やルールを検証します。表は呼び出しロールの権限とRLSに従い、連鎖は明示した場合だけ有効になります。

1回あたりの上限は1万要素・非圧縮入力配列32 MiB、出力は1要素8 MiB・合計32 MiB（テキスト本体）です。超過時はエラーになるため、大量データを処理する場合は入力を分割してください。縮退では、単発版と同様に未一致部分をそのまま返します。

### 自作文字表の一括診断とテーブル置換プレビュー

| 関数 | 戻り値と用途 |
| --- | --- |
| `diagnose_charset_batch(text[], regclass, name)` | 配列の各要素について入力添字、合否、不適合単位数、最初の不適合のスカラー位置・UTF-8バイト位置を返します。 |
| `preview_degrade_from_table(text, regclass, name, name, target [, allow_ascii, max_matches, chain])` | 元データを変更せず、縮退と同じ範囲・連鎖検査を行って実際に変わる箇所だけをプレビューします。 |
| `preview_replace_from_table(text, regclass, name, name [, max_matches, chain])` | 元データを変更せず、変更箇所の元入力内の位置・一致部分・置換先をプレビューします。 |

`diagnose_charset_batch` は1次元配列（最大10万要素、非圧縮の配列全体で32 MiBまで）を受け取り、元の添字とNULL要素を保持します。NULL要素の行では添字以外の列がNULL、合格時は位置列のみNULLになります。元テキスト自体は出力しません。結果順を保証したいSQLでは `ORDER BY input_index` を指定してください。空配列でも表の参照権限を検査します。

置換・縮退のプレビュー関数は、変更される箇所だけを左から返します。位置は元入力に対する1始まり、入力の上限は32 MiBです。表示件数は既定100で0〜1,000を指定でき、0を指定しても表・権限・連鎖を検査します。連鎖は既定で無効です。変換結果の全文は生成しないため、本実行時の出力サイズや縮退後に未一致箇所が残るかまでは保証しません。どちらも元テーブルを書き換えず、参照権限とRLSを尊重します。

### 自作文字表による列挙・抽出・一括抽出

| 関数 | 用途 |
| --- | --- |
| `scan_charset(value, charset_table, token_column [, only_invalid, max_rows])` | 自作文字表で照合した単位と位置を列挙します。既定では不適合単位のみ最大1,000行を返します。 |
| `keep_batch_in_charset(text[], charset_table, token_column)` | 配列の各要素から自作文字表に一致するトークンだけを残し、添字・順序・NULL要素を保って返します。 |
| `drop_batch_in_charset(text[], charset_table, token_column)` | 配列の各要素から自作文字表に一致するトークンを取り除き、添字・順序・NULL要素を保って返します。 |

- `keep_chars_in_charset` と `drop_chars_in_charset` は、判定と同じように各位置で最長の完全一致を選びます。採用したトークンは分割せず、一致しない部分はUnicodeスカラー単位で扱います。残す部分の順序と元のバイト列は変更せず、正規化もしません。表は参照権限とRLSに従って読み込み、NULLおよび空のトークンは照合に使いません。
- `scan_charset(value, charset_table, token_column [, only_invalid, max_rows])` は既定で不適合単位だけを最大1,000行返します。`only_invalid => false` を指定すると全単位を返します。最大行数は0〜10,000です。位置は1始まりで、登録した語句やIVSは最長一致の1単位として返します。戻り列は `scalar_position, utf8_byte_position, unit, scalar_count, valid` です。
- `keep_batch_in_charset(text[], charset_table, token_column)` と `drop_batch_in_charset(text[], charset_table, token_column)` は、それぞれ単発の抽出・除外と同じ結果を元の配列の添字・順序・NULL要素を保って返します。照合表の読み込みは配列あたり1回です。入力の上限は最大10万要素、非圧縮の配列全体で32 MiBです。空配列や結果0件の場合でも表の権限とRLSを確認します。

## 出力件数上限のまとめ

- `scan`・`preview_replace_from_json` の `max_rows` と `audit_summary` の `example_limit` は非負の整数で、独自の最大値はありません。0なら明細・例を返しません。
- `scan_cp932`・`scan_charset`・`rank_invalid_units` の最大出力は10,000、表置換プレビューは1,000、表監査は要約1行に加え例10,000件までです。
