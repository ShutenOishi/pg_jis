# Reuse the pinned EDB and MSVC setup/tests; no publish operations.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$OutDir)
$ErrorActionPreference = 'Stop'
$releaseDir = $PSScriptRoot
$OutDir = [IO.Path]::GetFullPath($OutDir)
# Dot-source the repo CI so the same checksum-pinned installed fixture and Run helper
# are available to test the ZIP without a second EDB download or a second build.
. (Join-Path $releaseDir '..\..\tests\windows.ps1')

$pgMajor = [int]($env:PG_JIS_TEST_PACKAGE.Split('.')[0])
$msvc = (Get-Item -LiteralPath (Get-Command cl.exe -CommandType Application).Source).VersionInfo.ProductVersion
$dll = Join-Path $testDir 'build\pg_jis.dll'
$rebuild = Join-Path $testDir 'rebuild'
& (Join-Path $releaseDir '..\build_windows.ps1') -PgConfig (Join-Path $bin 'pg_config.exe') -BuildDir $rebuild | Out-Null
$repeat = (Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $rebuild 'pg_jis.dll')).Hash
if ($repeat -ne (Get-FileHash -Algorithm SHA256 -LiteralPath $dll).Hash) { throw 'repeat build changed DLL bytes' }
Run 'python.exe' @((Join-Path $releaseDir 'package.py'),'windows','--out',$OutDir,'--major',"$pgMajor",
    '--dll',$dll,'--pg-version',$env:PG_JIS_TEST_SERVER_VERSION,'--edb-package',$env:PG_JIS_TEST_PACKAGE,
    '--edb-sha',$env:PG_JIS_TEST_SHA256,'--msvc',$msvc,'--toolset',$env:VCToolsVersion,'--sdk',$env:WindowsSDKVersion)
$zip = Join-Path $OutDir "pg_jis-v1.0.0-pg$pgMajor-windows-x64.zip"
$extracted = Join-Path $testDir 'release-extract'
Expand-Archive -LiteralPath $zip -DestinationPath $extracted
$pkgDll = Join-Path $extracted 'lib\pg_jis.dll'
$pgConfig = Join-Path $bin 'pg_config.exe'
$pglib = & $pgConfig '--pkglibdir'
if ($LASTEXITCODE -ne 0 -or !$pglib) { throw 'pg_config: pkglibdir' }
$pgshare = & $pgConfig '--sharedir'
if ($LASTEXITCODE -ne 0 -or !$pgshare) { throw 'pg_config: sharedir' }
$pgext = Join-Path $pgshare 'extension'
Copy-Item -LiteralPath $pkgDll -Destination (Join-Path $pglib 'pg_jis.dll') -Force
foreach ($name in @('pg_jis.control','pg_jis--1.0.sql')) {
    Copy-Item -LiteralPath (Join-Path $extracted "share\extension\$name") -Destination (Join-Path $pgext $name) -Force
}
$builtSha = (Get-FileHash -Algorithm SHA256 -LiteralPath $dll).Hash.ToLowerInvariant()
$zipDllSha = (Get-FileHash -Algorithm SHA256 -LiteralPath $pkgDll).Hash.ToLowerInvariant()
$installedSha = (Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $pglib 'pg_jis.dll')).Hash.ToLowerInvariant()
if ($builtSha -ne $zipDllSha -or $builtSha -ne $installedSha) { throw 'packaged DLL differs from the tested DLL' }

$dumpbin = (Get-Command dumpbin.exe -CommandType Application).Source
$started = $false
$abiLog = Join-Path $OutDir 'abi.txt'
& $dumpbin /headers /dependents /exports $pkgDll | Out-File -LiteralPath $abiLog -Encoding utf8
if ($LASTEXITCODE -ne 0 -or !(Select-String -LiteralPath $abiLog -SimpleMatch 'machine (x64)')) { throw 'dumpbin x64 check failed' }

try {
    Run 'pg_ctl.exe' @('-D',$data,'-o',"-h 127.0.0.1 -p $env:PGPORT",'-l',(Join-Path $testDir 'release-server.log'),'-w','start')
    $started = $true
    $env:PGDATABASE = 'postgres'
    Run 'psql.exe' @('-X','-v','ON_ERROR_STOP=1','-c','CREATE DATABASE pg_jis_zip_smoke TEMPLATE template0 ENCODING ''UTF8''')
    $env:PGDATABASE = 'pg_jis_zip_smoke'
    Run 'psql.exe' @('-X','-v','ON_ERROR_STOP=1','-c','CREATE EXTENSION pg_jis')
    $contract = @'
SELECT e.extversion || ':' || e.extnamespace::regnamespace::text || ':' || count(d.objid)
FROM pg_extension e
JOIN pg_depend d ON d.refclassid='pg_extension'::regclass AND d.refobjid=e.oid
JOIN pg_proc p ON d.classid='pg_proc'::regclass AND p.oid=d.objid
WHERE e.extname='pg_jis' AND d.deptype='e' AND p.pronamespace=e.extnamespace
GROUP BY e.extversion,e.extnamespace;
'@
    $actual = & psql.exe -XAt -v ON_ERROR_STOP=1 -c $contract
    if ($LASTEXITCODE -ne 0 -or $actual -ne '1.0:jis_ext:54') { throw "unexpected installed SQL contract: $actual" }
    $smoke = & psql.exe -XAt -v ON_ERROR_STOP=1 -c "SELECT current_setting('server_version_num') || ':' || current_setting('server_encoding') || ':' || jis_ext.is_cp932(U&'\6F22\5B57')::text || ':' || jis_ext.is_valid_cp932_record(decode('41fa40','hex'), ARRAY[1,2])::text"
    if ($LASTEXITCODE -ne 0 -or $smoke -ne "$($env:PG_JIS_TEST_SERVER_VERSION):UTF8:true:true") { throw "unexpected packaged DLL behavior: $smoke" }
    $receipt = [ordered]@{artifact=[IO.Path]::GetFileName($zip);postgresql_major=$pgMajor;
        server_version_num=[int]$env:PG_JIS_TEST_SERVER_VERSION;schema='jis_ext'; db_version='1.0';
        installed_functions=54; repeat_build_same_dll=$true; server_encoding='UTF8'; zip_install_test='passed';
        package_sha256=(Get-FileHash -Algorithm SHA256 -LiteralPath $zip).Hash.ToLowerInvariant();
        dll_sha256=$installedSha; run_id=$env:GITHUB_RUN_ID; run_attempt=$env:GITHUB_RUN_ATTEMPT}
    $receipt | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $OutDir 'runtime.json') -Encoding utf8
} finally {
    if ($started) { Run 'pg_ctl.exe' @('-D',$data,'-m','fast','-w','stop') }
}
