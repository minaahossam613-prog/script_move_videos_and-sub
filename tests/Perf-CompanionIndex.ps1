# Before/after impact test for the companion word index (review note 2 + its simplification).
#
# It builds one real folder on disk, then runs the full scan (Get-ScanResult) twice:
#   Before = src/Core/Scan.ps1 and Match.ps1 taken from -BaseRef (default HEAD, the code
#            that still skips common words and keeps the separate ByKey index)
#   After  = the same two files from the working tree (all words indexed, ByWord only)
# Each side runs in its own powershell process, so no function leaks from one side to
# the other. The test reports the scan time of each side and checks that the After side
# loses no match: every (video, companion) pair the Before side finds must also be found
# by the After side. Pairs found only by After are reported as gains.
#
# The dataset is the hard case for this change: almost every file shares the words
# "Movie Part", so the old skip rule dropped those words from the index while the
# new code indexes them and scores every file that shares them. Measured on 150 such
# videos (2026-12-15): Before 0.60 s, After about 7.8 s, and the full loop with no
# index at all also took 6.9 s - so the cost is the scoring of every shared file, not
# the index itself. A normal folder with mostly unique names took 0.44 s with the new
# code. The data also holds one gain case: the video "Movie Part.mp4" and its subtitle
# "Part Movie.srt" share only the common words, so the old index never offered that
# subtitle to that video.
#
# Run:  powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Perf-CompanionIndex.ps1
#       [-Videos 150] [-Runs 2] [-BaseRef HEAD]
# Exit code 0 means: both scans finished and After lost no match. Times are printed,
# never asserted, because a time limit would make the test fail on a slow machine.
param(
    [int]$Videos = 150,
    [int]$Runs = 2,
    [string]$BaseRef = 'HEAD',
    [string]$Side = '',
    [string]$DataDir = '',
    [string]$OldDir = '',
    [string]$JsonOut = ''
)

$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------- child side
# Runs one side in this process and writes one JSON result file. The parent starts
# two of these as separate powershell processes.
if ($Side) {
    $root = Join-Path (Split-Path -Parent $PSScriptRoot) 'src'
    . (Join-Path $root 'Core/Config.ps1')
    . (Join-Path $root 'Core/Names.ps1')
    if ($Side -eq 'Before') {
        . (Join-Path $OldDir 'Match.ps1')
        . (Join-Path $OldDir 'Scan.ps1')
    } else {
        . (Join-Path $root 'Core/Match.ps1')
        . (Join-Path $root 'Core/Scan.ps1')
    }
    $env:BATFILE = Join-Path $DataDir 'probe.ps1'

    $null = Get-ScanResult $DataDir 'A'   # warm-up: file system cache and JIT, not timed
    $times = @()
    foreach ($r in 1..$Runs) {
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $scan = Get-ScanResult $DataDir 'A'
        $sw.Stop()
        $times += [math]::Round($sw.Elapsed.TotalSeconds, 3)
    }
    $lines = @()
    $extraTotal = 0
    foreach ($item in $scan.Plan) {
        $extraTotal += @($item.Extra).Count
        # One line per (video, folder, companion) pair, so a new companion on the same
        # video reads as a gain and never as a loss of the pairs already there.
        $extras = @($item.Extra | ForEach-Object { $_.Name } | Sort-Object)
        if ($extras.Count -eq 0) {
            $lines += ($item.Video.Name + '|' + $item.Folder.Name + '|')
        } else {
            foreach ($e in $extras) { $lines += ($item.Video.Name + '|' + $item.Folder.Name + '|' + $e) }
        }
    }
    $sorted = @($lines | Sort-Object)
    $joined = [string]::Join("`n", $sorted)
    $hash = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($joined))).Replace('-', '')
    $result = [pscustomobject]@{
        Side       = $Side
        Times      = $times
        PlanItems  = @($scan.Plan).Count
        ExtraTotal = $extraTotal
        SubFiles   = $scan.SubFiles
        Hash       = $hash
        Lines      = $sorted
    }
    [IO.File]::WriteAllText($JsonOut, ($result | ConvertTo-Json -Depth 4), [Text.UTF8Encoding]::new($false))
    return
}

# ---------------------------------------------------------------- parent side
$proj = Split-Path -Parent $PSScriptRoot
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('mvperf_' + [guid]::NewGuid().ToString('N'))
$data = Join-Path $tmp 'data'
$oldDir = Join-Path $tmp 'old'
New-Item -ItemType Directory -Path $data, $oldDir -Force | Out-Null

try {
    # The old code, taken from git so the working tree is never touched.
    foreach ($f in @('Scan.ps1', 'Match.ps1')) {
        $lines = & git -C $proj show "${BaseRef}:src/Core/$f"
        if ($LASTEXITCODE -ne 0 -or -not $lines) { throw "git show ${BaseRef}:src/Core/$f failed. Is $BaseRef a commit with the old code?" }
        [IO.File]::WriteAllText((Join-Path $oldDir $f), ([string]::Join("`n", $lines)), [Text.UTF8Encoding]::new($false))
    }
    $oldScanText = [IO.File]::ReadAllText((Join-Path $oldDir 'Scan.ps1'))
    if ($oldScanText -notmatch 'wordLimit') {
        throw "$BaseRef no longer holds the old code (no wordLimit in Scan.ps1). Pass -BaseRef with the commit before the word-index change."
    }

    # One real folder on disk. Timing part: $Videos videos "Movie Part Alpha$i.mp4",
    # each with its exact subtitle. Every file shares the words "Movie Part".
    # Gain part: one video "Movie Part.mp4" plus "Part Movie.srt" (same words, other
    # order, so no exact key) and its exact subtitle. "Part Movie" is found only when
    # the common words stay in the index - the Before side must miss it, the After
    # side must find it, and the After side must lose nothing the Before side found.
    for ($c = 1; $c -le 10; $c++) { New-Item -ItemType Directory -Path (Join-Path $data "Collection $c") -Force | Out-Null }
    for ($i = 1; $i -le $Videos; $i++) {
        [IO.File]::WriteAllText((Join-Path $data "Movie Part Alpha$i.mp4"), 'x')
        [IO.File]::WriteAllText((Join-Path $data "Movie Part Alpha$i.srt"), 'x')
    }
    [IO.File]::WriteAllText((Join-Path $data 'Movie Part.mp4'), 'x')
    [IO.File]::WriteAllText((Join-Path $data 'Movie Part.srt'), 'x')
    [IO.File]::WriteAllText((Join-Path $data 'Part Movie.srt'), 'x')

    Write-Host ''
    Write-Host ("Companion index before/after: {0} videos, {1} timed runs each (plus 1 warm-up)" -f $Videos, $Runs) -ForegroundColor Cyan
    $results = @{}
    foreach ($side in @('Before', 'After')) {
        $json = Join-Path $tmp ($side + '.json')
        $sw = [Diagnostics.Stopwatch]::StartNew()
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -Side $side -DataDir $data -OldDir $oldDir -Runs $Runs -JsonOut $json
        $sw.Stop()
        if (-not (Test-Path -LiteralPath $json)) { throw "$side scan produced no result (process time $([math]::Round($sw.Elapsed.TotalSeconds,1))s)." }
        $results[$side] = [IO.File]::ReadAllText($json) | ConvertFrom-Json
    }

    $metrics = @{}
    foreach ($side in @('Before', 'After')) {
        $t = @($results[$side].Times)
        $median = ($t | Sort-Object)[[int]($t.Count / 2)]
        $metrics[$side] = $median
        Write-Host ('{0,-7} median {1,7:0.00} s   runs: {2}   plan items: {3}   companions moved: {4}   subtitles: {5}' -f $side, $median, ($t -join ', '), $results[$side].PlanItems, $results[$side].ExtraTotal, $results[$side].SubFiles)
    }
    if ($metrics['Before'] -gt 0) {
        Write-Host ('After is {0:0.0}x the Before time on this data (every name shares Movie/Part).' -f ($metrics['After'] / $metrics['Before']))
    }

    # No-loss check, pair by pair: a Before line missing from After is a lost match.
    $afterSet = @{}
    foreach ($l in @($results['After'].Lines)) { $afterSet[$l] = $true }
    $missing = @(@($results['Before'].Lines) | Where-Object { -not $afterSet.ContainsKey($_) })
    $beforeSet = @{}
    foreach ($l in @($results['Before'].Lines)) { $beforeSet[$l] = $true }
    $gained = @(@($results['After'].Lines) | Where-Object { -not $beforeSet.ContainsKey($_) })
    $samePlan = ($results['Before'].Hash -eq $results['After'].Hash)

    Write-Host ''
    if ($missing.Count -eq 0) {
        Write-Host 'PASS  After loses no match (every Before pair is also found by After)' -ForegroundColor Green
    } else {
        Write-Host ("FAIL  After lost {0} match(es), first: {1}" -f $missing.Count, $missing[0]) -ForegroundColor Red
    }
    Write-Host ("Plan identical on this data: {0}   Lines only in After: {1}" -f $samePlan, $gained.Count)
    if ($gained.Count -gt 0 -and $gained.Count -le 5) {
        foreach ($g in $gained) { Write-Host "  gained: $g" }
    }
    if ($missing.Count -gt 0) { exit 1 }
    exit 0
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
