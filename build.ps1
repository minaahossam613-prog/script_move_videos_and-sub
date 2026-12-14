# One command that builds every shipped file from src/.
# Run:  powershell -NoProfile -ExecutionPolicy Bypass -File .\build.ps1
#       .\build.ps1 -SkipExe          draw the icon, then build only move_videos.ps1 and .bat
#       .\build.ps1 -Version 1.3.0.0  build with another exe version
param(
    [switch]$SkipExe,
    [string]$Version = '1.2.0.0'
)
$ErrorActionPreference = 'Stop'

$root = $PSScriptRoot
$buildDir = Join-Path $root 'src\Build'

try {
    Write-Host '[1/3] Drawing the app icon (Mina.ico) ...'
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $buildDir 'Make-Icon.ps1')
    if ($LASTEXITCODE -ne 0) { throw "Make-Icon.ps1 failed (exit $LASTEXITCODE)" }

    Write-Host '[2/3] Building move_videos.ps1 and move_videos_part9.bat ...'
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $buildDir 'Build-SingleFile.ps1')
    if ($LASTEXITCODE -ne 0) { throw "Build-SingleFile.ps1 failed (exit $LASTEXITCODE)" }

    if ($SkipExe) {
        Write-Host 'Skipped the .exe build (-SkipExe).'
    } else {
        Write-Host "[3/3] Building MinaHossam_MoveVideos.exe (version $Version) ..."
        & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $buildDir 'Build-Exe.ps1') -Version $Version
        if ($LASTEXITCODE -ne 0) { throw "Build-Exe.ps1 failed (exit $LASTEXITCODE)" }
    }

    Write-Host 'Build OK.'
} catch {
    Write-Host "Build FAILED: $($_.Exception.Message)"
    exit 1
}

exit 0
