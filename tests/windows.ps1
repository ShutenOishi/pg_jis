# CI only: use a checksum-pinned PostgreSQL ZIP and a disposable local cluster.
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or !$env:RUNNER_TEMP) { throw 'Run only on a disposable Actions runner.' }
if ($env:PG_JIS_TEST_PACKAGE -notmatch '^[0-9]+\.[0-9]+-[0-9]+$' -or
    $env:PG_JIS_TEST_SHA256 -notmatch '^[0-9a-f]{64}$' -or
    $env:PG_JIS_TEST_SERVER_VERSION -notmatch '^[0-9]{6}$') {
    throw 'Expected a valid pinned PostgreSQL package, SHA-256 and server version.'
}
function Run([string]$program, [string[]]$argv) {
    & $program @argv
    if ($LASTEXITCODE -ne 0) { throw "$program failed ($LASTEXITCODE)" }
}
$testDir = Join-Path $env:RUNNER_TEMP ("pg-jis-" + [Guid]::NewGuid())
[void](New-Item -ItemType Directory $testDir)
$archiveName = ('postgresql-{0}-windows-x64-binaries.zip' -f $env:PG_JIS_TEST_PACKAGE)
$archive = Join-Path $testDir $archiveName
Run 'curl.exe' @('--fail','--silent','--show-error','--location','--retry','3','--connect-timeout','30',
                 '--output',$archive,"https://get.enterprisedb.com/postgresql/$archiveName")
if ((Get-FileHash -Algorithm SHA256 -LiteralPath $archive).Hash -ne $env:PG_JIS_TEST_SHA256) {
    throw "SHA-256 mismatch for $archiveName"
}
Run 'tar.exe' @('-xf',$archive,'-C',$testDir)
$bin = Join-Path $testDir 'pgsql\bin'
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (!$vs) { throw 'No Visual C++ toolchain' }
Import-Module (Join-Path $vs 'Common7\Tools\Microsoft.VisualStudio.DevShell.dll')
Enter-VsDevShell -VsInstallPath $vs -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64' | Out-Null
$env:PATH = "$bin;$env:PATH"
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
Run (Join-Path $bin 'pg_config.exe') @('--version')
& (Join-Path $root 'tools/build_windows.ps1') -PgConfig (Join-Path $bin 'pg_config.exe') -BuildDir (Join-Path $testDir 'build') -Install
$data = Join-Path $testDir 'data'
$pwFile = Join-Path $testDir 'pw'
$env:PGPASSWORD = [Guid]::NewGuid().ToString('N')
[IO.File]::WriteAllText($pwFile, $env:PGPASSWORD, [Text.Encoding]::ASCII)
$env:PGHOST = '127.0.0.1'
$env:PGPORT = '55491'
$env:PGUSER = 'postgres'
$env:PGDATABASE = 'postgres'
$env:PGCLIENTENCODING = 'UTF8'
$started = $false
Push-Location $root
try {
    Run 'initdb.exe' @('-D',$data,'-U','postgres','-A','scram-sha-256','-E','UTF8','--no-locale',"--pwfile=$pwFile")
    Remove-Item -LiteralPath $pwFile
    Run 'pg_ctl.exe' @('-D',$data,'-o',"-h 127.0.0.1 -p $env:PGPORT",'-l',(Join-Path $testDir 'server.log'),'-w','start')
    $started = $true
    $actualVersion = & (Join-Path $bin 'psql.exe') -XAt -v ON_ERROR_STOP=1 -c 'SHOW server_version_num'
    if ($LASTEXITCODE -ne 0 -or $actualVersion -ne $env:PG_JIS_TEST_SERVER_VERSION) {
        throw "Expected server_version_num=$env:PG_JIS_TEST_SERVER_VERSION, got $actualVersion"
    }
    Run 'psql.exe' @('-X','-v','ON_ERROR_STOP=1','-c','SELECT version()')
    Run 'psql.exe' @('-X','-v','ON_ERROR_STOP=1','-f','tests/test.sql')
    foreach ($test in (Get-ChildItem 'tests/test_*.sql' | Sort-Object Name)) {
        Run 'psql.exe' @('-X','-v','ON_ERROR_STOP=1','-f',$test.FullName)
    }
    Run 'python.exe' @('tests/check_repertoire.py')
    Run 'python.exe' @('tests/check_codec.py')
    $env:PG_CONFIG = Join-Path $bin 'pg_config.exe'
    $env:PG_JIS_TEST_DISPOSABLE = '1'
    Run 'python.exe' @('tests/test_install.py')
} finally {
    if ($started) { Run 'pg_ctl.exe' @('-D',$data,'-m','fast','-w','stop') }
    Pop-Location
    if (Test-Path $pwFile) { Remove-Item -LiteralPath $pwFile }
}
