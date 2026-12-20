# Run in an x64 Visual Studio developer shell. -Install is opt-in.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$PgConfig,
      [string]$BuildDir = (Join-Path $PSScriptRoot '..\build\win-x64'),
      [switch]$Install)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$pg = (Get-Command $PgConfig -CommandType Application -ErrorAction Stop).Source
function PgPath([string]$option) {
    $value = & $pg $option
    if ($LASTEXITCODE -ne 0) { throw "pg_config failed: $option" }
    return [string]$value
}

$inc = PgPath '--includedir-server'
$headers = @( (Join-Path $inc 'port\win32_msvc'), (Join-Path $inc 'port\win32'), $inc, (PgPath '--includedir') )
$implib = Join-Path (PgPath '--libdir') 'postgres.lib'
if (!(Test-Path (Join-Path $inc 'postgres.h')) -or !(Test-Path $implib)) {
    throw 'Install the server development headers and postgres.lib from this PostgreSQL distribution.'
}
$cl = (Get-Command cl.exe -CommandType Application -ErrorAction Stop).Source
$build = New-Item -ItemType Directory -Force -Path $BuildDir
$includes = @($headers | ForEach-Object { "/I$_" })
$files = @('pg_jis.c', 'pg_jis_charset.c', 'pg_jis_table_audit.c') |
    ForEach-Object { Join-Path $root $_ }
$linkOpts = @()
if ($env:PG_JIS_RELEASE_REPRODUCIBLE -eq '1') { $linkOpts = @('/Brepro', '/INCREMENTAL:NO') }
Push-Location $build.FullName
try {
    & $cl /nologo /TC /std:c11 /O2 /MD /utf-8 /LD /DWIN32 /D_WINDOWS /D_CRT_SECURE_NO_WARNINGS @includes @files /link @linkOpts $implib /MACHINE:X64 /OUT:pg_jis.dll
    if ($LASTEXITCODE -ne 0) { throw "MSVC compile/link failed ($LASTEXITCODE)" }
    if ($Install) {
        $lib = PgPath '--pkglibdir'
        $ext = Join-Path (PgPath '--sharedir') 'extension'
        Copy-Item -LiteralPath 'pg_jis.dll' -Destination $lib -Force
        foreach ($f in @('pg_jis.control','pg_jis--1.0.sql')) {
            Copy-Item -LiteralPath (Join-Path $root $f) -Destination $ext -Force
        }
    }
    Write-Output (Join-Path $build.FullName 'pg_jis.dll')
} finally { Pop-Location }
