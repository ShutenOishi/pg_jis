# 導入・配置・権限

PostgreSQL 15〜19の **UTF-8データベース** が対象です。UTF-8以外のデータベースでは `CREATE EXTENSION pg_jis` がエラーになり、拡張は導入されません。

CIではLinux x64・ARM64およびWindows x64でPostgreSQL 15〜19を検証しています。Windows ARM64は未検証です。Windows x64の公式ZIP導入およびMSVCビルドの手順はこのページの後半にあります。

## Linuxでのビルドと導入

Linuxでは、サーバーと同じメジャーバージョンの開発ヘッダー・PGXS・Cコンパイラを用意します。同一ホストで複数のPostgreSQLメジャーバージョンを扱う場合は、ビルドとインストールの両方で同じ `pg_config` を明示してください。

```sh
make PG_CONFIG=/path/to/pg_config
make install PG_CONFIG=/path/to/pg_config
```

```sql
SHOW server_encoding; -- UTF8
SELECT version FROM pg_available_extension_versions WHERE name = 'pg_jis'; -- 1.0のみ
CREATE EXTENSION pg_jis;
SELECT jis_ext.is_cp932('ｶﾞ①髙');
SELECT extversion, extnamespace::regnamespace
FROM pg_extension WHERE extname = 'pg_jis';
```

## データベースへの登録と権限管理

`CREATE EXTENSION` はデータベースごとに実行します。C拡張を導入できる管理者が実施し、通常アプリケーションのロールには拡張の更新権限やスキーマの `CREATE` 権限を付与しません。`pg_jis` は `public` スキーマに関数を作成しません。`SET search_path` を変更せず、上の例のようにスキーマ修飾して呼び出す運用を推奨します。

関数を呼び出すロールには、配置先スキーマの `USAGE` 権限と対象関数の `EXECUTE` 権限が必要です。関数の `EXECUTE` 権限はPostgreSQLの既定ACLで `PUBLIC` に付与されますが、専用スキーマの `USAGE` 権限は自動付与されません。必要な利用ロールにだけ `USAGE` 権限を付与してください。既定ACLはインストールを実行するロールの設定で変わり得るため、導入時に確認してください。

拡張専用スキーマで関数単位の実行権限も制限する場合は、管理者が `REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA jis_ext FROM PUBLIC;` を実行し、必要な関数とロールだけに明示的に許可します。将来の関数追加を伴う更新でも、この権限設定を再確認してください。

関数ごとに `EXECUTE` 権限を絞る場合、SQLラッパーの `is_0208(text,boolean)`、`is_0213(text,boolean)`、`is_cp932(text)` には、各ラッパーの実行権に加えて `is_valid(text,text,boolean)` の実行権も必要です。いずれも実行者権限（`SECURITY INVOKER`）です。`is_valid` に実行権を付与すると汎用判定も直接呼び出せるため、特定プロファイルだけに制限する要件は個別ラッパーの権限付与だけでは実現できません。

## 任意のスキーマに導入する

既定スキーマ（`jis_ext`）以外へ配置する場合は、管理者自身が所有する空の専用スキーマを用意します。未信頼のロールに `CREATE` 権限を許可した配置先は使えません。また、配置先の名前は `pg_` で始められません。

サーバー管理者が `pg_config --sharedir` 配下の `extension/pg_jis.control` を開き、`schema = 'jis_ext'` を `schema = 'app_jis'` のように任意の専用スキーマ名へ書き換えます。この設定はそのPostgreSQLインストールの全データベースに共通であり、同じPostgreSQLインストール内でデータベースごとに異なる配置先は設定できません。

すでに別のスキーマへ導入済みの拡張は、`pg_jis.control` を編集しても自動では移動しません。再インストール後は `pg_jis.control` の設定が既定値に戻っていないか確認してください。

```sql
BEGIN;
CREATE SCHEMA app_jis;
CREATE EXTENSION pg_jis WITH SCHEMA app_jis;
COMMIT;

SELECT app_jis.is_cp932('髙');
```

[運用とバックアップ復元](upgrade.md)も参照してください。

## Windows x64での導入とビルド

Windows x64のPostgreSQL 15〜19では、EDB版を使ったビルド・導入・SQL回帰をCIで確認しています。Windows ARM64は未検証です。

### 公式ZIPからの導入

Windows x64向け公式ZIPの正本は、本体リポジトリのGitHub Releasesです。対象のリリースに公式ZIPが掲載されている場合、ファイル名は `pg_jis-v1.0.0-pg15-windows-x64.zip` 〜 `pg_jis-v1.0.0-pg19-windows-x64.zip` です。同梱のDLLはビルド対象のメジャーバージョン専用のため、導入先PostgreSQLサーバーと一致するメジャーバージョンのZIPを選んでください。

公式ZIPが掲載されているリリースでは、各ZIPに加えて `SHA256SUMS.txt`、SPDX SBOM（各ZIPに対応する `.spdx.json`）、attestationが付属します。展開・配置する前に、対象ZIPのSHA-256、attestation、SBOMを検証してください。

各ZIPの内部構成は次の13件です。

- `lib/pg_jis.dll`
- `share/extension/pg_jis--1.0.sql`
- `share/extension/pg_jis.control`
- `LICENSE`
- `DATA-SOURCES.md`
- `LICENSES/` 配下の6件（`CPython.txt`、`ICU-Data.txt`、`JIS0208.txt`、`JIS0213-2004.txt`、`Unicode-3.0.txt`、`Windows-932-2000-NOTICE.txt`）
- `README-WINDOWS.md`
- `PACKAGE-INFO.json`

配置とデータベースへの登録は次の手順で行います。

1. 対象PostgreSQLインストールの `pg_config` を実行し、`pkglibdir` と `sharedir` を確認します。
2. 対象ディレクトリへの書込み権限のあるシェルで、展開したZIPの `lib/pg_jis.dll` を `pkglibdir` へ、`share/extension` 配下の2ファイル（`pg_jis--1.0.sql` と `pg_jis.control`）を `sharedir/extension` へコピーします。
3. ライセンス・通知・来歴文書（`LICENSE`、`DATA-SOURCES.md`、`LICENSES/` 配下6件など）はパッケージと一緒に保持します。
4. 対象のUTF-8データベースで `CREATE EXTENSION pg_jis;` を実行します。導入されるDB版は `1.0`、既定スキーマは `jis_ext` です。任意のスキーマに配置する場合は、`CREATE EXTENSION` を実行する前に配置先の `pg_jis.control` を編集してください。

PowerShellで手順1〜2を実行する例は次のとおりです（展開先ディレクトリで、書込み権限のあるシェルから実行します）。

```powershell
$pgConfig = 'C:\Program Files\PostgreSQL\17\bin\pg_config.exe'
$pkglibdir = & $pgConfig --pkglibdir
$sharedir = & $pgConfig --sharedir

Copy-Item '.\lib\pg_jis.dll' $pkglibdir
Copy-Item '.\share\extension\pg_jis--1.0.sql', '.\share\extension\pg_jis.control' (Join-Path $sharedir 'extension')
```

### ソースからのビルド（MSVC）

ソースからビルドする場合は、x64用のVisual Studio Developer PowerShellで対象のPostgreSQLの `pg_config.exe` を明示します。ビルドにはサーバーヘッダーと `postgres.lib` が必要です。ビルドのみではPostgreSQLのディレクトリへの書込みは行いません。

```powershell
.\tools\build_windows.ps1 -PgConfig 'C:\Program Files\PostgreSQL\17\bin\pg_config.exe'
```

生成物は `build\win-x64\pg_jis.dll` です。そのまま導入する場合は、対象ディレクトリへの書込み権限のあるシェルで同じコマンドに `-Install` を付けて実行します。DLL、制御ファイル、`1.0` のSQLが対象ディレクトリへコピーされます。データベースへの登録はLinuxと同じ `CREATE EXTENSION pg_jis;` です。生成されたDLLはビルドしたメジャーバージョン専用です。
