# pg_jis

PostgreSQLのUTF-8テキストを、JIS X 0208・JIS X 0213:2004・CP932の文字集合で検査するC拡張です。判定には[固定したUnicode対応プロファイル](docs/profiles.md)を使います。固定長ファイルや外部システムに渡す前に、使えない文字、バイト予算を超える位置、変換表の不整合をSQLで確認できます。`pg_jis` は判定時に文字を自動で正規化・置換しません。

[導入](docs/install.md) · [SQLクックブック](docs/cookbook.md) · [関数一覧](docs/api.md) · [更新・復元](docs/upgrade.md)

## はじめる

PostgreSQL 15〜19のUTF-8データベースが対象です。Linuxではサーバーと同じメジャーバージョンの開発ヘッダー、PGXS、Cコンパイラを用意します。

Windows x64向け公式ZIPの正本は、本体リポジトリのGitHub Releasesです。対象のリリースにZIPが掲載されている場合は、サーバーのメジャーバージョン（15〜19）に一致するものを選んでください。公式ZIPからの導入手順やMSVCでのソースビルド手順など、詳細は[導入ガイド](docs/install.md)を参照してください。

```sh
make PG_CONFIG=/path/to/pg_config
make install PG_CONFIG=/path/to/pg_config
```

```sql
CREATE EXTENSION pg_jis;
SELECT extversion FROM pg_extension WHERE extname = 'pg_jis'; -- 1.0
SELECT jis_ext.is_cp932('ｶﾞ①髙'); -- true
```

拡張は管理者がデータベースごとに導入します。既定スキーマは `jis_ext` であり、`public` にAPIを作らず、`search_path` の変更も不要です。導入できるDB版は **1.0** のみです。

別のスキーマへ配置する場合は、サーバー管理者がインストール済みの `pg_jis.control` の `schema = 'jis_ext'` を `schema = 'app_jis'` のように任意の専用スキーマ名へ書き換えてから導入します。配置先は1サーバーにつき1つです。

```sql
BEGIN;
CREATE SCHEMA app_jis;
CREATE EXTENSION pg_jis WITH SCHEMA app_jis;
COMMIT;
```

`public` やシステムスキーマは指定できません。大文字や日本語を含む名前は設定ファイルでは単一引用符、SQL識別子では二重引用符で囲みます（例：`schema = 'JIS_試験'` と `WITH SCHEMA "JIS_試験"`）。再インストールで `pg_jis.control` は既定値に戻り得るため、変更内容は保存して再適用してください。

権限とスキーマの詳細は[導入ガイド](docs/install.md)を参照してください。

## SQLで試す

```sql
SELECT jis_ext.is_0208('ABC日本語', true); -- ASCIIも許可
SELECT jis_ext.keep_chars('あ亜弌', '0208_level1'); -- 亜（第1水準漢字だけ）
SELECT * FROM jis_ext.diagnose_cp932('日A本', 4); -- 何文字目で上限を超えたか
SELECT * FROM jis_ext.scan('日本😀語', '0208'); -- 対象外の文字と位置
SELECT * FROM jis_ext.audit_summary(ARRAY['亜', '😀', '日😀'], '0208', 1);
SELECT encode(jis_ext.encode_cp932('Aｶﾞ'), 'hex'); -- 41b6de
SELECT encode(jis_ext.encode_cp932_fixed('日A', 5), 'hex'); -- 93fa412020
```

## 用途から探す

| やりたいこと | 主な関数 |
| --- | --- |
| JIS・CP932の範囲判定、対象外の位置と件数 | `diagnose`、`is_valid`、`first_invalid`、`matching_profiles`、`rank_invalid_units`、`scan` |
| 固定長の確認、CP932と生バイトの変換 | `fits_cp932`、`diagnose_cp932`、`clip_cp932`、`encode_cp932`、`encode_cp932_fixed`、`decode_cp932`、`decode_cp932_record`、`is_valid_cp932_record`、`encode_cp932_record`、`fits_cp932_record`、`diagnose_cp932_record`、`diagnose_cp932_fields`、`scan_cp932`、`canonicalize_cp932` |
| 一括監査、指定範囲の文字の抽出・除去 | `audit`、`audit_summary`、`keep_chars`、`drop_chars`、`replace_invalid` |
| 自作文字表の検査と整形 | `scan_charset`、`diagnose_charset`、`diagnose_charset_batch`、`keep_chars_in_charset`、`drop_chars_in_charset`、`audit_charset_table`、`prepare_charset_rows` |
| 置換表の点検・プレビュー・適用 | `audit_map_table`、`audit_degrade_table`、`prepare_map_rows`、`preview_replace_from_table`、`replace_from_table`、`degrade_from_table`、`preview_degrade_from_table`、`replace_batch_from_table` |

- 自作文字表による配列の一括絞り込みには、`keep_batch_in_charset`（表にある部分を残す）と `drop_batch_in_charset`（表にある部分を除く）を使えます。一括診断や一括フィルターでは、配列全体で文字表の読込を共有します。
- 置換プレビューは変更箇所の位置と置換前後を返すだけで、入出力のテーブルを書き換えません。
- 縮退後の出力全体が対象の文字集合に適合する必要がある場合は、`require_valid => true` を指定します。
- 変換結果を再適用する連鎖は明示指定した場合（`chain => true`）に限り、置換先全体が次のキーに完全一致するルールだけをたどります。

### 互換文字・外字・固定長を扱うとき

| 用途 | 関数と選び方 |
| --- | --- |
| 半角カナ、NEC特殊文字、IBM拡張を含む古いWindowsファイル | `is_cp932`（テキスト）または `scan_cp932`（原本バイト）。現行プロファイルに割当のある符号を受け入れ、半角を全角には変えません。 |
| 同じ文字を表す別の符号を含むファイル | `is_valid_cp932_record` で取込判定、`scan_cp932` の `raw` / `canonical_code` で差を確認。再符号化は正準バイトを選ぶので、元のファイルを戻すなら原本を `bytea` で保持します。 |
| 波ダッシュ・マイナス・円記号の扱いを納品先ごとに決めたい | `inspect_unit` / `matching_profiles` で所属を確認し、必要な差替えだけ自作の表でプレビューします。似た見た目でも自動では置換しません。 |
| 用途別・部署別の外字やIVSを管理したい | `cp932` はCP932のユーザー定義外字に対応するU+E000〜U+E757を扱います。特定の外字だけを許す／独自の列を許すなら文字表と `scan_charset` を使います。字形や独自バイトの割当を推測しません。 |

ここでいう「厳密」は同じ入力を常に同じ規則で扱うという意味であり、復号できる非正準符号まで拒否するという意味ではありません。具体的な例は[互換用途のSQL例](docs/cookbook.md#互換文字と元バイトを区別する)を参照してください。

[SQLクックブック](docs/cookbook.md) · [関数一覧](docs/api.md) · [文字集合・位置の仕様](docs/profiles.md) · [更新・トラブル対応](docs/upgrade.md)

## 検証とライセンス

組み込みの参照表を使う判定では、バイト長を数えるだけの場合に変換後の文字列を作成しません。利用者のテーブルを参照する関数では、実行ロールの権限とRLSが適用されます。

CIではLinux x64・ARM64およびWindows x64（MSVC）でPostgreSQL 15〜19を対象とし、SQL回帰、文字コード照合、カスタムスキーマのダンプ・復元を検証しています。Windows ARM64とmacOSは未検証です。詳細は[検証・測定方法](docs/performance.md)を参照してください。

本拡張の独自コードと文書には [PostgreSQL License](LICENSE) が適用されます。JIS・CP932 の生成済み対応表をこのライセンスで再許諾するものではありません。表の由来と適用される通知は [DATA-SOURCES.md](DATA-SOURCES.md) と [LICENSES/](LICENSES/) を参照してください。

不具合の報告や質問は GitHub Issues、セキュリティ上の問題は GitHub の非公開の脆弱性報告を利用してください。
