# Builds the packaged .exe from the built move_videos.ps1.
# Run:  powershell -NoProfile -ExecutionPolicy Bypass -File .\src\Build\Build-Exe.ps1
param(
    [string]$Root = (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)),
    [string]$Version = '1.2.0.0'
)
$ErrorActionPreference = 'Stop'

Import-Module ps2exe -ErrorAction Stop

$inputFile  = Join-Path $Root 'move_videos.ps1'
$outputFile = Join-Path $Root 'MinaHossam_MoveVideos.exe'
if (-not (Test-Path -LiteralPath $inputFile)) { throw "Run Build-SingleFile.ps1 first. Missing: $inputFile" }

# the icon is optional: the .exe builds without it when Make-Icon.ps1 did not run
$iconFile = Join-Path $Root 'Mina.ico'
$iconArg = @{}
if (Test-Path -LiteralPath $iconFile) { $iconArg['iconFile'] = $iconFile }

Invoke-PS2EXE -InputFile $inputFile -OutputFile $outputFile -noConsole -STA -x64 @iconArg `
    -title 'Move Videos' -description 'Move Videos' -product 'Move Videos' `
    -company 'Mina Hossam' -version $Version -copyright 'Mina Hossam' -noOutput

Write-Host "Built MinaHossam_MoveVideos.exe (version $Version)"
