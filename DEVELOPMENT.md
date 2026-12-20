# 開発と検証

pg_jisはC拡張です。既定スキーマは `jis_ext` です。[導入ガイド](docs/install.md)に権限と専用スキーマの要件があります。

CP932の幅判定は中間バイト列を作らず、一括監査は同じ走査で違反数と先頭位置を集計します。符号化は64スカラー単位のビット表から正準符号を引きます。置換プレビューは元データを変更しません。

Windows x64 / PostgreSQL 15〜19は、CIでEDBのバイナリーZIPをリビジョンとSHA-256で固定し、メジャーごとにMSVCビルド・隔離クラスタでのSQL回帰・文字コード照合・カスタムスキーマ復元を行います。Linux x64とARM64はPG15〜19で同じテストを実行します。Windowsの検証版を更新するときは、公式チェックサムに基づいてCIの版番号とSHA-256をセットで更新します。性能比較には同一CPU・入力の対照版を使います。


Linux x64 / PG19のCIでは通常ビルドの回帰後に、C拡張をUndefinedBehaviorSanitizer（検出時停止）で再ビルドします。計装シンボルを確認し、SQL回帰と参照コーデック照合を再実行します。CP932照合では単独の符号候補に加えて、正準・非正準の符号や混在幅、不正な末尾を含む固定シードの2,048ストリームを検査します。

## 配布時のライセンス表記

- 本体の SPDX 識別子は `PostgreSQL`。PGXN の `META.json` を作成するときは [PGXN Meta Spec の license](https://pgxn.org/spec/#license) に従い `"license": "postgresql"` とします。これは本体の識別子であり、生成済み対応表を再許諾するものではありません。
- ソース兼PGXN ZIP 1件と、PostgreSQL 15〜19用のWindows x64 ZIP 5件には、それぞれ、ルートの `LICENSE`、`DATA-SOURCES.md`、`LICENSES/` 配下の第三者通知を同梱します。バイナリに表を埋め込む場合も同じです。成果物を展開し、同梱ファイルが承認済みソースとバイト単位で一致することを確認します。
- 公開前には各表の原典固有の通知も確認し、該当する著作権表示・条件は本文を変更せず `LICENSES/` に収め、`DATA-SOURCES.md` から対応付けます。たとえば [CPython が参照する JIS X 0213:2004 表の冒頭](https://github.com/python/cpython/blob/2c2462afc5d978d31f3d073001fc202d269917ff/Tools/unicode/python-mappings/jisx0213-2004-std.txt#L1-L10) には原表独自の表示があります。出典や再配布条件が未解決の表は配布しません。

## 文字対応表の検証

固定入力と再生成・差分出力の手順は [DATA-SOURCES.md](DATA-SOURCES.md) に集約します。
通常CIはソースをダウンロードせず、オフライン生成検証、SQL、参照codec比較を使います。
公開候補では固定一次入力の3 SHA-256、再生成した4ファイルのバイト一致、全差分JSON、
Linux x64 / PG19のUBSan、および6件すべてのZIPを展開して第三者通知を照合した結果を記録してください。

配布物はこの6件のZIPと日英のAPIリファレンスPDF 2件、計8件です。公開時は配布物ごとに1件のSPDX JSONを、同じ検品済み成果物から取り出します。`SHA256SUMS.txt` で配布物8件とSPDX JSON 8件を照合し、正式な公開経路で各配布物のSLSA来歴証明とSPDX証明を1件ずつ確認します。Privateの検品結果は署名済みの証明ではありません。

全境界のリリース前実測は、UTF-8の使い捨てクラスタに `CREATE EXTENSION pg_jis`
を実行し、サーバー停止後、権限のないOSユーザーで次のように再実行します。
```sh
python3 tests/audit_sql_mappings.py \
  /path/to/pinned-maps /path/to/pg/bin /path/to/disposable-pgdata /path/to/scratch postgres
```
この検証は一次入力を独立したパーサで読み、全格納可能スカラーと25組、長さ0〜2の全バイト列、
復号・正準符号・幅の±1・欄境界の診断を、実際のSQL経由で照合します。
本番DBには使いません。ネットアクセスや追加のCIジョブは不要です。
