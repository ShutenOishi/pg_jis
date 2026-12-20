# 検証と性能の読み方

バイト長だけが必要なら `octet_length_cp932` を使い、変換後のバイト列が必要なときだけ `encode_cp932` で出力を確保します。件数と先頭位置を同時に得る場合は、配列なら一括の `audit`、単一文字列なら `diagnose` を使うと重複した走査を避けられます。範囲判定だけであれば、最初の違反で停止する `is_valid` 系が適しています。

利用者の表を使う自作文字表・変換表の関数は、権限とRLSを適用した内容をその呼び出しのスナップショットで読み込みます。組み込み表を使う判定と異なり表を読むコストを伴います。また、表の内容が更新される前提のため、これらは `STABLE` として定義されており、`IMMUTABLE` な式に置き換えてはいけません。

## 手元のDBで確認する

検証には空のテスト用UTF-8データベースを使います。本番データベースでは拡張の導入やベンチマークを実行しないでください。特に復元回帰 `tests/test_install.py` はテストの間だけサーバー側の拡張制御ファイルを書き換え、使い捨てのデータベースを作成します。データベース名を変えるだけでは隔離できないため、専用のPostgreSQL環境かCIでだけ `PG_JIS_TEST_DISPOSABLE=1` を指定して実行してください。

```sh
PGDATABASE=pg_jis_test make test-sql
PGDATABASE=pg_jis_test python3 tests/check_repertoire.py
make check-tables
psql -X -d pg_jis_bench -f tests/benchmark.sql
```

記録にはPostgreSQLの正確な版、CPU/OS、コンパイラと最適化、行数・文字構成・違反位置、JITや並列設定、中央値と繰り返し回数を添えてください。先頭に不適合があるデータと、末尾まで走査するデータは分けます。DB内部の文字列圧縮・外部格納（TOAST）やキャッシュ状況も結果を左右します。

比較するクエリは出力・合否・エラー時の意味を揃えます。たとえばEUC-JPへの変換だけではJIS X 0208判定とは同じになりません。性能は使うソース、入力、サーバー構成で変わるため、必要な条件で測ってください。

## 処理特性と個別ベンチマーク

実測の入力・クエリ・測定条件は [BENCHMARK.md](../BENCHMARK.md) を参照してください。以下では、主要機能ごとの処理特性と、個別のベンチマークスクリプトの実行方法を説明します。

### 変換表の連鎖・バッチ・最長一致

```sh
psql -X -d pg_jis_bench -f tests/benchmark_table_chain.sql
psql -X -d pg_jis_bench -f tests/benchmark_table_batch.sql
```

連鎖ベンチマークは、連鎖先がなくても終点確認が必要な表に対して、同じ出力になる単発・連鎖モードを比較します。バッチベンチマークは、行ごとの呼び出しと、表の読込・整列・終点解決を1回にまとめる呼び出しを比較します。どちらも結果の一致を検証してから計測します。

置換・縮退・テーブル置換プレビューは、先頭バイトから候補範囲へ直接進み、候補が1つに絞られると残りのバイトをまとめて比較します。複数のキーが重なる場合は最長のキーを選びます。別ビルドの比較用ライブラリ（`baseline_library`）を指定すると、2,562ルールと4種類の入力（変換対象の多い日本語、対象外中心の日本語、IVSや接頭辞の混在、ASCII中心）で全件の出力一致と実行時間を確認できます。

```sh
psql -X -d pg_jis_bench -v baseline_library=/absolute/path/to/baseline.so -f tests/benchmark_table_prefix.sql
```

### 自作文字表の照合と一括処理

自作文字表の検索では、各候補の先頭バイトを直接引き、完全一致できるトークンのスカラー数を表の読込時に確定します。また、`keep_batch_in_charset` などの一括処理では配列全体で検索表を共有します。別ビルドの比較用ライブラリ（`baseline_library`）を指定すると、判定・不適合数・最初の位置が全件一致することを確認してから測定できます。

```sh
psql -X -d pg_jis_bench -v baseline_library=/absolute/path/to/baseline.so -f tests/benchmark_charset_lookup.sql
```

### 走査と件数集計

`scan(..., only_invalid => true)` は、許可されたASCIIが続く部分を8バイトずつ読み飛ばします。スカラー位置とUTF-8バイト位置には、読み飛ばした分も正しく加算されます。日本語の走査、厳格JISでのASCII不適合、全件表示のいずれでも同じ判定規則を使います。複数のビルドを比較する場合は、`tests/benchmark_scan.sql` で結果行が一致することを確かめてから測定できます。

`invalid_count` も先頭のASCII区間をまとめて処理します。

### CP932の符号化・固定長出力・復号・正準化

`encode_cp932` はASCIIと半角カナを直接変換し、漢字などはUnicodeの64スカラーごとのビット表で収録の有無と正準コードの位置を求めます。正規化や代替文字への変換は行いません。サーバーと同じPostgreSQLでビルドした信頼できる比較用ライブラリ（`baseline_library`）を指定すると、使い捨てデータベースで入力ごとに出力バイトの一致を確認してから、5種類の入力を交互に8回計測できます。

```sh
psql -X -d pg_jis_bench -v baseline_library=/absolute/path/to/baseline.so -f tests/benchmark_encode.sql
```

固定長出力に `encode_cp932_fixed` を使うと、幅の検証と符号化を同じ走査で行い、出力バッファーの末尾を直接埋めます。別途の変換長計算や埋め文字列の連結は不要です。次のベンチマークは3方式の出力バイトの一致を確認し、短い混在文字列と長い日本語文字列のそれぞれで測定します。

```sh
psql -X -d pg_jis_bench -f tests/benchmark_encode_fixed.sql
```

通常の符号化と固定長出力は、先頭の連続ASCIIをまとめてコピーし、長いASCII先頭区間のない入力では通常の文字単位ループを使います。復号はNULのないASCIIをまとめて読み、拡張可能な変換バッファーをそのまま結果にします。固定長出力と復号は、次のベンチマークで別ビルドの比較用ライブラリ（`baseline_library`）と全件の出力一致を確認してから4種類の入力で計測できます。

```sh
psql -X -d pg_jis_bench -v baseline_library=/absolute/path/to/baseline.so -f tests/benchmark_cp932_io.sql
```

生バイト側の `first_invalid_cp932` は先頭のASCIIを8バイトずつ検査し、NULや非ASCIIを含む位置から通常の検査に進みます。最初の不正位置だけが必要なら `first_invalid_cp932`、元の符号と正準符号まで確認したいなら `scan_cp932` を使います。

`canonicalize_cp932` はUTF-8への中間変換を行わず、元の符号がすべて正準であれば同じバイト列を返します。原本を書き換える操作ではありません。
