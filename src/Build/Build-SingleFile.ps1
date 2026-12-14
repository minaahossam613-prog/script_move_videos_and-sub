# Builds the two shipped files from src/. Do not edit move_videos.ps1 or the .bat by hand.
# Run:  powershell -NoProfile -ExecutionPolicy Bypass -File .\src\Build\Build-SingleFile.ps1
param(
    [string]$Root = (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
)
$ErrorActionPreference = 'Stop'

$order = @(
    'src/Header.ps1',
    'src/Core/Config.ps1',
    'src/Core/Names.ps1',
    'src/Core/Match.ps1',
    'src/Core/Scan.ps1',
    'src/Core/Move.ps1',
    'src/Core/Settings.ps1',
    'src/Core/Background.ps1',
    'src/Ui/Text.ps1',
    'src/Ui/Console.ps1',
    'src/Ui/Window.ps1',
    'src/Main.ps1',
    'src/Error.ps1'
)

$nl = "`n"
$text = ''
$headerText = ''
foreach ($rel in $order) {
    $p = Join-Path $Root $rel
    if (-not (Test-Path -LiteralPath $p)) { throw "Missing file: $rel" }
    $part = [IO.File]::ReadAllText($p).Replace("`r`n", $nl)
    if ($rel -eq 'src/Header.ps1') {
        $headerText = $part.TrimEnd($nl)
        $text = $headerText
        continue
    }
    if ($rel -eq 'src/Core/Config.ps1') {
        # every function comes after the stop mark, so the .bat can split the file there
        $text += $nl + $nl + "`$ErrorActionPreference = 'Stop'" + $nl + 'try {' + $nl
    }
    if ($rel -eq 'src/Error.ps1') {
        $text += $nl + $part.TrimStart($nl)
        continue
    }
    $text += $part.TrimEnd($nl) + $nl + $nl
}

$outPs1 = Join-Path $Root 'move_videos.ps1'
[IO.File]::WriteAllText($outPs1, ($text -replace "`n", "`r`n"), (New-Object Text.UTF8Encoding($true)))

# the .bat carries the same body, from the stop mark to the end
$stopMark = "`$ErrorActionPreference = 'Stop'"
$body = $text.Substring($text.IndexOf($stopMark))
$chcpLine = 'chcp 65001 >' + 'nul'
$batLines = @(
    '@echo off',
    $chcpLine,
    'mode con cols=100 lines=45',
    'set "BATDIR=%~dp0"',
    'set "BATFILE=%~f0"',
    'set "SELFFILE=%~f0"',
    'powershell -NoProfile -ExecutionPolicy Bypass -Command "$c = Get-Content -LiteralPath $env:SELFFILE -Encoding UTF8 -Raw; Invoke-Expression (($c -split ''#PS_START#'')[-1])"',
    'exit /b',
    '',
    '#PS_START#'
)
$batText = ($batLines -join $nl) + $nl + $body
$outBat = Join-Path $Root 'move_videos_part9.bat'
[IO.File]::WriteAllText($outBat, ($batText -replace "`n", "`r`n"), (New-Object Text.UTF8Encoding($false)))

Write-Host "Built move_videos.ps1 ($([IO.File]::ReadAllText($outPs1).Length) chars)"
Write-Host "Built move_videos_part9.bat ($([IO.File]::ReadAllText($outBat).Length) chars)"
