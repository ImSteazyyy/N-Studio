<#
.SYNOPSIS
  Frees disk space by deleting the folders that Flutter, Gradle and Cargo rebuild by themselves.

.DESCRIPTION
  Deletes: build/, .dart_tool/, android/.gradle, android/app/build, native/icon_core/target, rust/target.
  Nothing else is touched: no source files, no release/ folder (unless you pass -OldReleases), no keys.
  The next build is slower (a cold Cargo build takes several minutes) and needs `flutter pub get`
  (flutter build runs it for you).

  Gradle and Kotlin daemons keep files of build/ open, so the script stops them first.
  This also stops the daemons of other Gradle projects on this PC; they restart by themselves.

.PARAMETER DryRun
  Only shows what would be deleted and how big it is.

.PARAMETER Yes
  Does not ask for confirmation.

.PARAMETER OldReleases
  Also deletes the old release folders next to the project (D:\Claude\Icon Formatter\release\*),
  keeping the newest one (by name). Ask yourself first: these hold APKs you may want to keep.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File tool\clean_build.ps1 -DryRun
  powershell -ExecutionPolicy Bypass -File tool\clean_build.ps1
#>
[CmdletBinding()]
param(
    [switch]$DryRun,
    [switch]$Yes,
    [switch]$OldReleases
)

$ErrorActionPreference = 'Stop'

# Project folder = the folder above tool\
$project = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$repoRoot = (Resolve-Path (Join-Path $project '..')).Path

function Get-FolderSize([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return 0 }
    $sum = (Get-ChildItem -LiteralPath $path -Recurse -Force -File -ErrorAction SilentlyContinue |
        Measure-Object -Property Length -Sum).Sum
    if ($null -eq $sum) { return 0 }
    return [int64]$sum
}

function Format-Size([int64]$bytes) {
    if ($bytes -ge 1GB) { return ('{0:N1} GB' -f ($bytes / 1GB)) }
    if ($bytes -ge 1MB) { return ('{0:N0} MB' -f ($bytes / 1MB)) }
    return ('{0:N0} KB' -f ($bytes / 1KB))
}

$targets = @(
    'build',
    '.dart_tool',
    'android\.gradle',
    'android\app\build',
    'native\icon_core\target',
    'rust\target'
) | ForEach-Object { Join-Path $project $_ }

if ($OldReleases) {
    $releaseRoot = Join-Path $repoRoot 'release'
    if (Test-Path -LiteralPath $releaseRoot) {
        $dirs = Get-ChildItem -LiteralPath $releaseRoot -Directory | Sort-Object Name
        if ($dirs.Count -gt 1) {
            $targets += ($dirs | Select-Object -First ($dirs.Count - 1) | ForEach-Object { $_.FullName })
        }
    }
}

# A running build would be broken by the cleanup.
$busy = Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -in 'dart', 'flutter', 'cargo', 'rustc' }
if ($busy -and -not $DryRun) {
    Write-Warning ('A build or test seems to be running: ' + (($busy | Select-Object -ExpandProperty ProcessName -Unique) -join ', '))
    if (-not $Yes) {
        $a = Read-Host 'Continue anyway? (y/N)'
        if ($a -notmatch '^[yYsS]') { Write-Host 'Stopped.'; exit 1 }
    }
}

Write-Host ''
Write-Host 'Folders to delete:' -ForegroundColor Cyan
$total = [int64]0
$existing = @()
foreach ($t in $targets) {
    if (Test-Path -LiteralPath $t) {
        $s = Get-FolderSize $t
        $total += $s
        $existing += $t
        Write-Host ('  {0,10}  {1}' -f (Format-Size $s), $t)
    }
}
if ($existing.Count -eq 0) {
    Write-Host '  (nothing to delete, already clean)'
    exit 0
}
Write-Host ('  {0,10}  total' -f (Format-Size $total)) -ForegroundColor Yellow
Write-Host ''

if ($DryRun) { Write-Host 'Dry run: nothing was deleted.'; exit 0 }

if (-not $Yes) {
    $a = Read-Host 'Delete them now? (y/N)'
    if ($a -notmatch '^[yYsS]') { Write-Host 'Stopped.'; exit 1 }
}

# Gradle and Kotlin daemons hold files of build/ open.
$daemons = Get-CimInstance Win32_Process -Filter "Name='java.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -match 'GradleDaemon|KotlinCompileDaemon|kotlin-build-tools' }
foreach ($d in $daemons) {
    try { Stop-Process -Id $d.ProcessId -Force -ErrorAction Stop; Write-Host ('Stopped Gradle/Kotlin daemon ' + $d.ProcessId) } catch { }
}
if ($daemons) { Start-Sleep -Seconds 3 }

$failed = @()
foreach ($t in $existing) {
    try {
        Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction Stop
        Write-Host ('Deleted ' + $t)
    } catch {
        # a locked file: try once more after a short wait
        Start-Sleep -Seconds 2
        try {
            Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction Stop
            Write-Host ('Deleted ' + $t)
        } catch {
            $failed += $t
            Write-Warning ('Could not delete (a file is in use): ' + $t)
        }
    }
}

Write-Host ''
if ($failed.Count -gt 0) {
    Write-Host 'Some folders are still locked. Close Android Studio / the emulator / any terminal running a build and run the script again.' -ForegroundColor Yellow
    exit 2
}
Write-Host ('Done. About {0} freed.' -f (Format-Size $total)) -ForegroundColor Green
