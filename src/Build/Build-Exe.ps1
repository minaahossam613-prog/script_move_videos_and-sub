# Builds the packaged .exe from the built move_videos.ps1.
# Run:  powershell -NoProfile -ExecutionPolicy Bypass -File .\src\Build\Build-Exe.ps1
param(
    [string]$Root = (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)),
    [string]$Version = ''
)
$ErrorActionPreference = 'Stop'

# The version is kept in build.ps1 only. No default here, so a direct run says what is missing.
if (-not $Version) {
    throw 'Missing -Version. Run build.ps1, or pass a version: -Version 1.2.0.0'
}
if ($Version -notmatch '^\d+\.\d+\.\d+\.\d+$') {
    throw "Bad -Version '$Version'. Use four numbers, like 1.2.0.0"
}

# Give a clear message with the install command when ps2exe is missing.
if (-not (Get-Module -ListAvailable -Name ps2exe)) {
    throw 'ps2exe is not installed. Install it with: Install-Module ps2exe'
}

Import-Module ps2exe -ErrorAction Stop

$inputFile  = Join-Path $Root 'move_videos.ps1'
$outputFile = Join-Path $Root 'MinaHossam_MoveVideos.exe'
if (-not (Test-Path -LiteralPath $inputFile)) { throw "Run Build-SingleFile.ps1 first. Missing: $inputFile" }

# the icon is optional: the .exe builds without it when Make-Icon.ps1 did not run
$iconFile = Join-Path $Root 'Mina.ico'
$iconArg = @{}
if (Test-Path -LiteralPath $iconFile) { $iconArg['iconFile'] = $iconFile }

. (Join-Path $PSScriptRoot 'Verify-Exe.ps1')

# ps2exe can fail without an error. Keep the start time and check the file after the build.
$started = Get-Date
Invoke-PS2EXE -InputFile $inputFile -OutputFile $outputFile -noConsole -STA -x64 @iconArg `
    -title 'Move Videos' -description 'Move Videos' -product 'Move Videos' `
    -company 'Mina Hossam' -version $Version -copyright 'Mina Hossam' -noOutput
$info = Assert-ExeOutput $outputFile $started

Write-Host "Built MinaHossam_MoveVideos.exe (version $Version, $($info.Length) bytes)"
