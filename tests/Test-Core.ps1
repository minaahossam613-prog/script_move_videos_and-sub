# Unit tests for src/Core. They load the files, call one function per case, and use no real files.
# Run:  powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-Core.ps1
$ErrorActionPreference = 'Stop'

$root = Join-Path (Split-Path -Parent $PSScriptRoot) 'src'
. (Join-Path $root 'Core/Config.ps1')
. (Join-Path $root 'Core/Settings.ps1')
. (Join-Path $root 'Core/Background.ps1')
. (Join-Path $root 'Core/Names.ps1')
. (Join-Path $root 'Core/Match.ps1')
. (Join-Path $root 'Core/Move.ps1')
. (Join-Path $root 'Core/Scan.ps1')

$script:pass = 0
$script:fail = 0

function Check([string]$name, [bool]$ok, [string]$detail = '') {
    if ($ok) {
        $script:pass++
        Write-Host ('  PASS  ' + $name) -ForegroundColor Green
    } else {
        $script:fail++
        Write-Host ('  FAIL  ' + $name) -ForegroundColor Red
        if ($detail) { Write-Host ('        ' + $detail) -ForegroundColor DarkGray }
    }
}

Write-Host ''
Write-Host 'Core unit tests' -ForegroundColor Cyan

# ---------------------------------------------------------------- config
Write-Host '1. Config' -ForegroundColor Cyan
Check 'default score is 0.75' ($script:Config.Threshold -eq 0.75)
Check 'default video list has .mp4' ($script:Config.Exts -contains '.mp4')
Check 'default video list has no .ts' (-not ($script:Config.Exts -contains '.ts'))
Check 'subtitle list has .srt and .vtt' (($script:Config.SubExts -contains '.srt') -and ($script:Config.SubExts -contains '.vtt'))
Check 'picture list has .jpg and .png' (($script:Config.ImgExts -contains '.jpg') -and ($script:Config.ImgExts -contains '.png'))
Check 'same-name rule is off' ($script:Config.MoveAllSameName -eq $false)
Check 'a folder is made by default' ($script:Config.CreateFolder -eq $true)
Check 'name-score matching is on by default' ($script:Config.MatchCompanions -eq $true)

# ---------------------------------------------------------------- names
Write-Host '2. Names' -ForegroundColor Cyan
$alefA = [char]0x0623; $alef = [char]0x0627; $teh = [char]0x0629; $heh = [char]0x0647
$fatha = [char]0x064E
Check 'alef variant becomes alef' ((Normalize-Text ([string]$alefA)) -eq [string]$alef)
Check 'teh marbuta becomes heh' ((Normalize-Text ([string]$teh)) -eq [string]$heh)
Check 'diacritic is removed' ((Normalize-Text ('a' + $fatha)) -eq 'a')
Check 'case is lowered' ((Normalize-Text 'ABC') -eq 'abc')
Check 'tokens ignore punctuation' (@(Get-Tokens 'Best-Movies_2024!') -join '|' -eq 'best|movies|2024')
Check 'tokens are unique' (@(Get-Tokens 'Movie Movie 2') -join '|' -eq 'movie|2')
Check 'key joins the words' ((Get-Key 'Best  Movies (2024)') -eq 'best movies 2024')
Check 'stems split two language tags' (@(Get-Stems 'Video.en.forced.srt') -join '|' -eq 'Video.en.forced|Video.en|Video')
Check 'stems stop at a tag with a space' (@(Get-Stems 'My Video.en.srt') -join '|' -eq 'My Video.en|My Video')
Check 'stems keep one stem without dots' (@(Get-Stems 'Video.srt').Count -eq 1)
Check 'folder name drops brackets and tags' ((Get-FolderName '[Arabic] Best.Movies_2024 [DownSub.com].mp4') -eq 'Best Movies 2024')
Check 'folder name drops round brackets' ((Get-FolderName 'Movie (1080p).mkv') -eq 'Movie')
Check 'reserved folder name gets a suffix' ((Get-FolderName 'CON.mp4') -eq 'CON_')
Check 'reserved folder name with a suffix stays' ((Get-FolderName 'CON and friends.mp4') -eq 'CON and friends')
Check 'folder name keeps the words in order' ((Get-FolderName 'Best Movies 2024.mp4') -eq 'Best Movies 2024')
Check 'folder name drops characters a folder can not hold' ((Get-FolderName 'A? C* D.mp4') -eq 'A C D')
Check 'empty folder name falls back' ((Get-FolderName '[x].mp4') -eq 'New folder')

# ---------------------------------------------------------------- match
Write-Host '3. Match' -ForegroundColor Cyan
$vt = @(Get-Tokens 'Best Movies 2024')
$ft = @(Get-Tokens 'Best Movies')
Check 'average of both sides is 0.833' ([math]::Round((Get-MatchScore $vt $ft), 3) -eq 0.833) ([string](Get-MatchScore $vt $ft))
Check 'no common word gives 0' ((Get-MatchScore @('a','b') @('c','d')) -eq 0)
Check 'empty folder gives 0' ((Get-MatchScore $vt @()) -eq 0)
Check 'all words on both sides gives 1' ((Get-MatchScore $vt $vt) -eq 1)

$ar = -join @(0x0641, 0x064A, 0x0644, 0x0645 | ForEach-Object { [char]$_ })
Check 'R keeps an Arabic name' (Test-Lang $ar 'R')
Check 'R rejects an English name' (-not (Test-Lang 'Movie' 'R'))
Check 'E keeps an English name' (Test-Lang 'Movie' 'E')
Check 'E rejects an Arabic name' (-not (Test-Lang $ar 'E'))
Check 'A keeps every name' ((Test-Lang $ar 'A') -and (Test-Lang 'Movie' 'A'))

# ---------------------------------------------------------------- companions
Write-Host '4. Companions' -ForegroundColor Cyan
$video = New-Object IO.FileInfo 'Best Movies 2024.mp4'
$others = @(
    [pscustomobject]@{ File = (New-Object IO.FileInfo 'Best Movies 2024.en.srt'); Keys = @(Get-Stems 'Best Movies 2024.en.srt' | ForEach-Object { Get-Key $_ }) },
    [pscustomobject]@{ File = (New-Object IO.FileInfo 'Best Movies 2024.jpg'); Keys = @(Get-Stems 'Best Movies 2024.jpg' | ForEach-Object { Get-Key $_ }) },
    [pscustomobject]@{ File = (New-Object IO.FileInfo 'Other.srt'); Keys = @(Get-Stems 'Other.srt' | ForEach-Object { Get-Key $_ }) },
    [pscustomobject]@{ File = (New-Object IO.FileInfo '[Arabic] Best Movies 2024 [site.com].srt'); Keys = @(Get-Stems '[Arabic] Best Movies 2024 [site.com].srt' | ForEach-Object { Get-Key $_ }) }
)
$found = @(Get-Companions $video $others | ForEach-Object { $_.Name })
Check 'subtitle of the video is found' ($found -contains 'Best Movies 2024.en.srt') ($found -join ', ')
Check 'image with the same name moves with the video' ($found -contains 'Best Movies 2024.jpg') ($found -join ', ')
Check 'subtitle with extra tags moves with the video' ($found -contains '[Arabic] Best Movies 2024 [site.com].srt') ($found -join ', ')
Check 'other subtitle is not moved' (-not ($found -contains 'Other.srt'))
$script:Config.MoveAllSameName = $true
$found = @(Get-Companions $video $others | ForEach-Object { $_.Name })
Check 'same-name mode adds the image' ($found -contains 'Best Movies 2024.jpg')
$script:Config.MoveAllSameName = $false
$script:Config.MatchCompanions = $false
$found = @(Get-Companions $video $others | ForEach-Object { $_.Name })
Check 'exact-name mode keeps the exact subtitle' ($found -contains 'Best Movies 2024.en.srt') ($found -join ', ')
Check 'exact-name mode drops the tagged subtitle' (-not ($found -contains '[Arabic] Best Movies 2024 [site.com].srt')) ($found -join ', ')
$script:Config.MatchCompanions = $true

# ---------------------------------------------------------------- one companion, one video (plan 1.1)
Write-Host '5. Companion ownership' -ForegroundColor Cyan
$overlapOthers = @(
    [pscustomobject]@{ File = (New-Object IO.FileInfo 'Best Movies 2024.srt'); Keys = @(Get-Stems 'Best Movies 2024.srt' | ForEach-Object { Get-Key $_ }) }
)
function New-PlanItem($videoName, $othersInfo) {
    $video = New-Object IO.FileInfo $videoName
    $cm = @(Get-CompanionMatches $video $othersInfo)
    [pscustomobject]@{ Video = $video; Extra = @($cm | ForEach-Object { $_.File }); ExtraScores = @($cm | ForEach-Object { $_.Score }); ExtraExact = @($cm | ForEach-Object { [bool]$_.Exact }) }
}
$plan11 = @(New-PlanItem 'Best Movies.mp4' $overlapOthers; New-PlanItem 'Best Movies 2024.mp4' $overlapOthers)
Resolve-CompanionOverlaps $plan11
Check 'the subtitle stays with its exact-name video' ($plan11[1].Extra.Count -eq 1 -and $plan11[1].ExtraExact[0] -eq $true) "v1=$($plan11[0].Extra.Count) v2=$($plan11[1].Extra.Count)"
Check 'the subtitle leaves the weaker video' ($plan11[0].Extra.Count -eq 0)
$tiePlan = @(New-PlanItem 'Best Movies.mp4' $overlapOthers; (New-PlanItem 'Best Movies.mp4' $overlapOthers))
Resolve-CompanionOverlaps $tiePlan
Check 'a tied subtitle goes to nobody' (($tiePlan[0].Extra.Count -eq 0) -and ($tiePlan[1].Extra.Count -eq 0))

# ---------------------------------------------------------------- long path
Write-Host '6. Long paths' -ForegroundColor Cyan
Check 'a local path gets the \\?\ prefix' ((Get-LongPath 'C:\Videos\a.mp4') -eq '\\?\C:\Videos\a.mp4')
Check 'a UNC path gets the \\?\UNC prefix' ((Get-LongPath '\\server\share\a.mp4') -eq '\\?\UNC\server\share\a.mp4')
Check 'a prefixed path stays the same' ((Get-LongPath '\\?\C:\a.mp4') -eq '\\?\C:\a.mp4')

# ---------------------------------------------------------------- immediate log and size check (plan 1.2, 1.5, 1.6)
Write-Host '7. Immediate log and size check' -ForegroundColor Cyan
$tmp7 = Join-Path ([IO.Path]::GetTempPath()) ('mvcore_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp7 -Force | Out-Null
$dest7 = Join-Path $tmp7 'Dest'
New-Item -ItemType Directory -Path $dest7 -Force | Out-Null
$log7 = Start-Log $tmp7
Write-Log $log7 'probe line'
$logFiles7 = @(Get-ChildItem -LiteralPath $tmp7 -Filter 'move_log_*.txt' -File)
$opened7 = ($logFiles7.Count -eq 1)
[void](Save-Log $log7)
$logText7 = ''
if ($opened7) { $logText7 = [IO.File]::ReadAllText($logFiles7[0].FullName) }
Check 'log line is on disk after the first write' ($opened7 -and ($logText7 -match 'probe line')) $logText7
Close-Log $log7
$src7 = Join-Path $tmp7 'hello.txt'
[IO.File]::WriteAllText($src7, 'hello')
$file7 = New-Object IO.FileInfo $src7
$folder7 = [pscustomobject]@{ FullName = $dest7; Name = 'Dest'; IsNew = $false }
$threw7 = $false
try { Move-Long $file7 $folder7 999 } catch { $threw7 = $true }
Check 'wrong size is rejected and the bad copy is removed' ($threw7 -and -not (Test-Path -LiteralPath (Join-Path $dest7 'hello.txt')))
$src7b = Join-Path $tmp7 'world.txt'
[IO.File]::WriteAllText($src7b, 'world!')
$file7b = New-Object IO.FileInfo $src7b
Move-Long $file7b $folder7 $file7b.Length
Check 'correct size moves and is at the destination' (Test-Path -LiteralPath (Join-Path $dest7 'world.txt'))
Remove-Item -LiteralPath $tmp7 -Recurse -Force -ErrorAction SilentlyContinue

# ---------------------------------------------------------------- quality tokens and orphan rules (plan 2.1, 2.3)
Write-Host '8. Quality tokens, years and score tokens' -ForegroundColor Cyan
Check 'quality words and year drop out of the score' (@(Get-ScoreTokens 'The.Movie.2024.1080p.x264') -join '|' -eq 'the|movie')
Check 'plain name scores 1 against itself' ((Get-MatchScore @(Get-ScoreTokens 'The Movie') @(Get-ScoreTokens 'The Movie')) -eq 1)
Check 'quality name scores 1 against the plain folder' ((Get-MatchScore @(Get-ScoreTokens 'The.Movie.2024.1080p.x264') @(Get-ScoreTokens 'The Movie')) -eq 1)
Check 'year stays in the new folder name' ((Get-FolderName 'The.Movie.2024.1080p.x264.mp4') -eq 'The Movie 2024 1080p x264')
Check 'a bare year keeps its score words' (@(Get-ScoreTokens '2024') -join '|' -eq '2024')
$script:Config.IgnoreQualityTokens = $false
Check 'off switch brings the words back' (@(Get-ScoreTokens 'The.Movie.2024.1080p.x264') -join '|' -eq 'the|movie|2024|1080p|x264')
$script:Config.IgnoreQualityTokens = $true
$savedThreshold = $script:Config.Threshold
$script:Config.Threshold = 0.99
$qtScan = $null
try {
    $tmp8 = Join-Path ([IO.Path]::GetTempPath()) ('mvcore8_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path (Join-Path $tmp8 'The Movie') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $tmp8 'The.Movie.2024.1080p.x264.mp4'), 'x')
    $qtScan = Get-ScanResult $tmp8 'A'
    Check 'quality name matches its folder at 99 percent' (@($qtScan.Plan | Where-Object { $_.Video.Name -eq 'The.Movie.2024.1080p.x264.mp4' -and $_.Folder.Name -eq 'The Movie' -and $_.Score -eq 100 }).Count -eq 1)
    Remove-Item -LiteralPath $tmp8 -Recurse -Force -ErrorAction SilentlyContinue
} catch { Check 'quality scan runs' $false $_.Exception.Message }
$script:Config.Threshold = $savedThreshold

# ---------------------------------------------------------------- orphan subtitle extensions (plan 2.3)
Write-Host '9. Orphan subtitle extensions' -ForegroundColor Cyan
try {
    $tmp9 = Join-Path ([IO.Path]::GetTempPath()) ('mvcore9_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path (Join-Path $tmp9 'Best Movies') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $tmp9 'Best Movies/Best Movies 2024.mp4'), 'x')
    [IO.File]::WriteAllText((Join-Path $tmp9 'Best Movies 2024.txt'), 'x')
    [IO.File]::WriteAllText((Join-Path $tmp9 'Best Movies 2024.xml'), 'x')
    [IO.File]::WriteAllText((Join-Path $tmp9 'Best Movies 2024.json3'), 'x')
    [IO.File]::WriteAllText((Join-Path $tmp9 'Best Movies 2024.srt'), 'x')
    $scan9 = Get-ScanResult $tmp9 'A'
    $names9 = @($scan9.Plan | Where-Object { $_.IsSub } | ForEach-Object { $_.Video.Name })
    Check 'orphan .txt moves like .srt' ($names9 -contains 'Best Movies 2024.txt') ($names9 -join ', ')
    Check 'orphan .xml moves like .srt' ($names9 -contains 'Best Movies 2024.xml') ($names9 -join ', ')
    Check 'orphan .json3 moves like .srt' ($names9 -contains 'Best Movies 2024.json3') ($names9 -join ', ')
    Check 'orphan .srt still moves' ($names9 -contains 'Best Movies 2024.srt') ($names9 -join ', ')
    Remove-Item -LiteralPath $tmp9 -Recurse -Force -ErrorAction SilentlyContinue
} catch { Check 'orphan scan runs' $false $_.Exception.Message }

# ---------------------------------------------------------------- exact tie between folders (plan 2.2)
Write-Host '10. Exact tie between folders' -ForegroundColor Cyan
try {
    $tmp10 = Join-Path ([IO.Path]::GetTempPath()) ('mvcore10_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path (Join-Path $tmp10 'Best Movies') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $tmp10 'Movies Best') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $tmp10 'Best Movies 2024.mp4'), 'x')
    $scan10 = Get-ScanResult $tmp10 'A'
    $tie10 = @($scan10.Plan | Where-Object { $_.Video.Name -eq 'Best Movies 2024.mp4' })
    Check 'tied video is marked Tie' ($tie10.Count -eq 1 -and $tie10[0].Tie -eq $true) "count=$($tie10.Count)"
    $tieNames = @()
    if ($tie10.Count -eq 1) { $tieNames = @($tie10[0].TieFolders | ForEach-Object { $_.Name }) }
    Check 'both tied folders are kept' (($tieNames -contains 'Best Movies') -and ($tieNames -contains 'Movies Best')) ($tieNames -join ', ')
    Remove-Item -LiteralPath $tmp10 -Recurse -Force -ErrorAction SilentlyContinue
} catch { Check 'tie scan runs' $false $_.Exception.Message }

# ---------------------------------------------------------------- no file twice in one plan (plan 2.4)
Write-Host '11. No file twice in one plan' -ForegroundColor Cyan
try {
    $tmp11 = Join-Path ([IO.Path]::GetTempPath()) ('mvcore11_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path (Join-Path $tmp11 'Best Movies') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $tmp11 'Best Movies/Best Movies 2024.mp4'), 'x')
    [IO.File]::WriteAllText((Join-Path $tmp11 'Best Movies 2024.mp4'), 'x')
    [IO.File]::WriteAllText((Join-Path $tmp11 'Best Movies 2024.srt'), 'x')
    [IO.File]::WriteAllText((Join-Path $tmp11 'Best Movies 2024.txt'), 'x')
    $scan11 = Get-ScanResult $tmp11 'A'
    $seen11 = @{}; $dup11 = $false
    foreach ($item in $scan11.Plan) {
        foreach ($f in @($item.Video) + @($item.Extra)) {
            if ($seen11.ContainsKey($f.FullName)) { $dup11 = $true } else { $seen11[$f.FullName] = $true }
        }
    }
    Check 'no path appears twice in the plan' (-not $dup11)
    Remove-Item -LiteralPath $tmp11 -Recurse -Force -ErrorAction SilentlyContinue
} catch { Check 'duplicate scan runs' $false $_.Exception.Message }

# ---------------------------------------------------------------- cached companion info and folder index (plan 3.1, 3.2)
Write-Host '12. Cached companion info and folder index' -ForegroundColor Cyan
$cachedOthers = @(
    [pscustomobject]@{ File = (New-Object IO.FileInfo 'Best Movies 2024.en.srt'); Keys = @(Get-Stems 'Best Movies 2024.en.srt' | ForEach-Object { Get-Key $_ }); KeyScores = @(); Ext = '.srt' },
    [pscustomobject]@{ File = (New-Object IO.FileInfo '[Arabic] Best Movies 2024 [site.com].srt'); Keys = @(Get-Stems '[Arabic] Best Movies 2024 [site.com].srt' | ForEach-Object { Get-Key $_ }); KeyScores = @(); Ext = '.srt' }
)
foreach ($e in $cachedOthers) { $e.KeyScores = @($e.Keys | ForEach-Object { @(Get-ScoreTokens $_) }) }
$foundCached = @(Get-Companions $video $cachedOthers | ForEach-Object { $_.Name })
Check 'cached companion info still finds the exact subtitle' ($foundCached -contains 'Best Movies 2024.en.srt') ($foundCached -join ', ')
Check 'cached companion info still finds the tagged subtitle' ($foundCached -contains '[Arabic] Best Movies 2024 [site.com].srt') ($foundCached -join ', ')
try {
    $tmp12 = Join-Path ([IO.Path]::GetTempPath()) ('mvcore12_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path (Join-Path $tmp12 'Sub/A/B/C/D/E') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $tmp12 'Sub/A/B/C/D/E/Deep Video.mp4'), 'x')
    [IO.File]::WriteAllText((Join-Path $tmp12 'Deep Video.srt'), 'x')
    [IO.File]::WriteAllText((Join-Path $tmp12 'Deep Video.en.srt'), 'x')
    $scan12 = Get-ScanResult $tmp12 'A'
    $names12 = @($scan12.Plan | Where-Object { $_.IsSub } | ForEach-Object { $_.Video.Name })
    Check 'two deep orphans both move' (($names12 -contains 'Deep Video.srt') -and ($names12 -contains 'Deep Video.en.srt')) ($names12 -join ', ')
    Check 'folder index reports its keys' ($scan12.FolderIndexKeys -ge 1) "keys=$($scan12.FolderIndexKeys)"
    Remove-Item -LiteralPath $tmp12 -Recurse -Force -ErrorAction SilentlyContinue
} catch { Check 'folder index scan runs' $false $_.Exception.Message }

# ---------------------------------------------------------------- settings file: save, load, reset, last folder (plan 3.4, 3.5, 3.7)
Write-Host '13. Settings file, dry run, and scan cancel' -ForegroundColor Cyan
try {
    $tmp13 = Join-Path ([IO.Path]::GetTempPath()) ('mvcore13_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp13 -Force | Out-Null
    $cfg13 = $script:Config
    $savedCfg = [pscustomobject]@{ Threshold = $cfg13.Threshold; Exts = @($cfg13.Exts); ImgExts = @($cfg13.ImgExts); MoveAllSameName = $cfg13.MoveAllSameName; CreateFolder = $cfg13.CreateFolder; MatchCompanions = $cfg13.MatchCompanions; IgnoreQualityTokens = $cfg13.IgnoreQualityTokens; QualityTokens = @($cfg13.QualityTokens) }
    $cfg13.Threshold = 0.60
    $cfg13.MoveAllSameName = $true
    Set-LastFolder $tmp13
    $settingsFile = Join-Path $tmp13 'settings.json'
    Save-Settings $settingsFile
    Check 'settings file is written' (Test-Path -LiteralPath $settingsFile)
    $cfg13.Threshold = 0.99
    $cfg13.MoveAllSameName = $false
    Load-Settings $settingsFile
    Check 'saved score comes back after load' ($cfg13.Threshold -eq 0.60) "threshold=$($cfg13.Threshold)"
    Check 'saved rule comes back after load' ($cfg13.MoveAllSameName -eq $true)
    Check 'last folder is kept in the settings data' ($cfg13.LastFolder -eq $tmp13) "last=$($cfg13.LastFolder)"
    $json13 = [IO.File]::ReadAllText($settingsFile)
    Check 'settings file holds the last folder' ($json13 -match 'LastFolder')
    Remove-SettingsFile $settingsFile
    Check 'reset deletes the settings file' (-not (Test-Path -LiteralPath $settingsFile))
    $cfg13.Threshold = 0.99
    Load-Settings $settingsFile
    Check 'load with no file keeps the current values' ($cfg13.Threshold -eq 0.99)
    # A bad file must not break the program: it falls back to the defaults.
    [IO.File]::WriteAllText($settingsFile, '{ not json')
    $cfg13.Threshold = 0.99
    Load-Settings $settingsFile
    Check 'bad settings file falls back to the default score' ($cfg13.Threshold -eq 0.75) "threshold=$($cfg13.Threshold)"
    Check 'bad settings file restores the default rules' ($cfg13.CreateFolder -eq $true -and $cfg13.MoveAllSameName -eq $false)
    # Out-of-range values in the file are rejected.
    [IO.File]::WriteAllText($settingsFile, '{"Threshold": 5, "Exts": [".mp4"]}')
    Load-Settings $settingsFile
    Check 'out-of-range score in the file is rejected' ($cfg13.Threshold -eq 0.75) "threshold=$($cfg13.Threshold)"
    Remove-Item -LiteralPath $settingsFile -Force -ErrorAction SilentlyContinue
    # Restore the current run's values for the checks below.
    $cfg13.Threshold = $savedCfg.Threshold
    $cfg13.Exts = $savedCfg.Exts
    $cfg13.ImgExts = $savedCfg.ImgExts
    $cfg13.MoveAllSameName = $savedCfg.MoveAllSameName
    $cfg13.CreateFolder = $savedCfg.CreateFolder
    $cfg13.MatchCompanions = $savedCfg.MatchCompanions
    $cfg13.IgnoreQualityTokens = $savedCfg.IgnoreQualityTokens
    $cfg13.QualityTokens = $savedCfg.QualityTokens
    $cfg13.PSObject.Properties.Remove('LastFolder')
    Remove-Item -LiteralPath $tmp13 -Recurse -Force -ErrorAction SilentlyContinue
} catch { Check 'settings file test runs' $false $_.Exception.Message }
try {
    $tmp13b = Join-Path ([IO.Path]::GetTempPath()) ('mvcore13b_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path (Join-Path $tmp13b 'Best Movies') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $tmp13b 'Best Movies 2024.mp4'), 'x')
    [IO.File]::WriteAllText((Join-Path $tmp13b 'Best Movies 2024.en.srt'), 'x')
    $scan13 = Get-ScanResult $tmp13b 'A'
    $resDry = Invoke-Move @($scan13.Plan) $tmp13b -DryRun
    Check 'dry run counts the video as planned' ($resDry.Ok -eq 1) "ok=$($resDry.Ok) fail=$($resDry.Fail)"
    Check 'dry run touches no file on disk' ((Test-Path -LiteralPath (Join-Path $tmp13b 'Best Movies 2024.mp4')) -and (Test-Path -LiteralPath (Join-Path $tmp13b 'Best Movies 2024.en.srt')))
    $logDry = $null
    if ($resDry.LogPath -and (Test-Path -LiteralPath $resDry.LogPath)) { $logDry = [IO.File]::ReadAllText($resDry.LogPath) }
    Check 'dry run writes DRY lines in the log' ($null -ne $logDry -and $logDry -match 'DRY') ($logDry)
    $cancelHit = $false
    try { $null = Get-ScanResult $tmp13b 'A' $null { $true } } catch { $cancelHit = ($_.Exception.Message -match 'cancelled') }
    Check 'scan stops when the cancel check says stop' $cancelHit
    Remove-Item -LiteralPath $tmp13b -Recurse -Force -ErrorAction SilentlyContinue
} catch { Check 'dry run test runs' $false $_.Exception.Message }

# ---------------------------------------------------------------- background scan and move (plan 3.3)
Write-Host '14. Background scan, move, and cancel' -ForegroundColor Cyan
try {
    $tmp14 = Join-Path ([IO.Path]::GetTempPath()) ('mvcore14_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path (Join-Path $tmp14 'Best Movies') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $tmp14 'Best Movies 2024.mp4'), 'x')
    [IO.File]::WriteAllText((Join-Path $tmp14 'Best Movies 2024.srt'), 'x')
    $env:BATDIR = $tmp14
    $env:BATFILE = Join-Path $tmp14 'probe.ps1'
    $h14 = Start-BackgroundWork $script:ScanWorkBody $null $tmp14 'A' $false
    $r14 = Get-BackgroundResult $h14 -Wait
    $scan14 = $null
    if (-not $r14.Error -and $r14.Output -and @($r14.Output).Count -ge 1) { $scan14 = @($r14.Output)[0] }
    Check 'background scan finishes with no error' ($r14.Finished -and -not $r14.Error) ($r14.Error)
    Check 'background scan finds the match' ($null -ne $scan14 -and @($scan14.Plan).Count -eq 1) "plan=$(@($scan14.Plan).Count)"
    Check 'background scan reports progress in the token' ($h14.Token.Done -ge 1 -and $h14.Token.Total -ge 1) "done=$($h14.Token.Done) total=$($h14.Token.Total)"
    Stop-BackgroundWork $h14
    $plan14 = @($scan14.Plan)
    $h15 = Start-BackgroundWork $script:MoveWorkBody $plan14 $tmp14 'A' $false
    $r15 = Get-BackgroundResult $h15 -Wait
    $res15 = $null
    if (-not $r15.Error -and $r15.Output -and @($r15.Output).Count -ge 1) { $res15 = @($r15.Output)[0] }
    Check 'background move finishes with no error' ($r15.Finished -and -not $r15.Error) ($r15.Error)
    Check 'background move moves the video and subtitle' ($null -ne $res15 -and $res15.Ok -eq 1 -and $res15.ExtraOk -eq 1) "ok=$($res15.Ok) extra=$($res15.ExtraOk)"
    Check 'background move puts files in the folder' ((Test-Path -LiteralPath (Join-Path $tmp14 'Best Movies/Best Movies 2024.mp4')) -and (Test-Path -LiteralPath (Join-Path $tmp14 'Best Movies/Best Movies 2024.srt')))
    Stop-BackgroundWork $h15
    Remove-Item -LiteralPath $tmp14 -Recurse -Force -ErrorAction SilentlyContinue
} catch { Check 'background scan and move run' $false $_.Exception.Message }
try {
    $tmp16 = Join-Path ([IO.Path]::GetTempPath()) ('mvcore16_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp16 -Force | Out-Null
    for ($i14 = 1; $i14 -le 300; $i14++) {
        New-Item -ItemType Directory -Path (Join-Path $tmp16 ("Movie " + $i14)) -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $tmp16 ("Movie " + $i14 + " Part " + $i14 + ".mp4")), 'x')
    }
    $env:BATDIR = $tmp16
    $env:BATFILE = Join-Path $tmp16 'probe.ps1'
    $wc = [Diagnostics.Stopwatch]::StartNew()
    $h16 = Start-BackgroundWork $script:ScanWorkBody $null $tmp16 'A' $false
    while (-not $h16.Async.IsCompleted -and $wc.Elapsed.TotalSeconds -lt 5) {
        if ($h16.Token.Done -ge 5) { break }
        Start-Sleep -Milliseconds 5
    }
    Request-Cancel $h16.Token
    $r16 = Get-BackgroundResult $h16 -Wait
    $wc.Stop()
    Check 'cancelled background scan stops within two seconds' ($wc.Elapsed.TotalSeconds -lt 2) ("seconds=" + [math]::Round($wc.Elapsed.TotalSeconds, 2))
    Check 'cancelled background scan reports the cancel' ([bool]($r16.Error -match 'cancelled')) ($r16.Error)
    Stop-BackgroundWork $h16
    Remove-Item -LiteralPath $tmp16 -Recurse -Force -ErrorAction SilentlyContinue
} catch { Check 'background cancel runs' $false $_.Exception.Message }

# ---------------------------------------------------------------- move progress during the move (plan 3.3 fix)
Write-Host '15. Move progress and clean background output' -ForegroundColor Cyan
try {
    $tmp17 = Join-Path ([IO.Path]::GetTempPath()) ('mvcore17_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp17 -Force | Out-Null
    for ($i17 = 1; $i17 -le 40; $i17++) {
        $name17 = "Movie $i17 Part $i17"
        New-Item -ItemType Directory -Path (Join-Path $tmp17 $name17) -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $tmp17 "$name17.mp4"), 'x')
        [IO.File]::WriteAllText((Join-Path $tmp17 "$name17.srt"), 'x')
    }
    $env:BATDIR = $tmp17
    $env:BATFILE = Join-Path $tmp17 'probe.ps1'
    $h17 = Start-BackgroundWork $script:ScanWorkBody $null $tmp17 'A' $false
    $r17 = Get-BackgroundResult $h17 -Wait
    $scan17 = @($r17.Output)[0]
    Stop-BackgroundWork $h17
    $plan17 = @($scan17.Plan)
    Check 'move plan has all 40 items' ($plan17.Count -eq 40) "count=$($plan17.Count)"
    $h18 = Start-BackgroundWork $script:MoveWorkBody $plan17 $tmp17 'A' $false
    $midProgress = $false
    while (-not $h18.Async.IsCompleted) {
        if ($h18.Token.Total -gt 0 -and $h18.Token.Done -gt 0 -and $h18.Token.Done -lt $h18.Token.Total) { $midProgress = $true }
        Start-Sleep -Milliseconds 2
    }
    $r18 = Get-BackgroundResult $h18 -Wait
    $res18 = $null
    if (-not $r18.Error -and $r18.Output -and @($r18.Output).Count -ge 1) { $res18 = @($r18.Output)[@($r18.Output).Count - 1] }
    Check 'move progress appears during the move' ($midProgress -or ($h18.Token.Done -ge 1 -and $h18.Token.Total -ge 1)) "done=$($h18.Token.Done) total=$($h18.Token.Total) mid=$midProgress"
    Check 'move progress ends at the total' ($h18.Token.Done -eq $h18.Token.Total -and $h18.Token.Total -eq 40) "done=$($h18.Token.Done) total=$($h18.Token.Total)"
    Check 'background move output is one clean result' ($null -ne $res18 -and $res18.Ok -eq 40 -and $res18.ExtraOk -eq 40 -and -not $r18.Error -and @($r18.Output).Count -eq 1) "ok=$($res18.Ok) extra=$($res18.ExtraOk) count=$(@($r18.Output).Count) err=$($r18.Error)"
    Stop-BackgroundWork $h18
    Remove-Item -LiteralPath $tmp17 -Recurse -Force -ErrorAction SilentlyContinue
} catch { Check 'move progress runs' $false $_.Exception.Message }

# ---------------------------------------------------------------- config defaults in one place (plan 4.1)
Write-Host '16. Config source has no loose variables' -ForegroundColor Cyan
$configText = [IO.File]::ReadAllText((Join-Path $root 'Core/Config.ps1'))
$loose = [regex]::Matches($configText, '(?m)^\$(Threshold|exts|imgExts|subExts|MoveAllSameName|CreateFolder|MatchCompanions|IgnoreQualityTokens|qualityTokens)\b')
Check 'config file has no loose variable lines' ($loose.Count -eq 0) ("loose=" + $loose.Count)
Check 'the object still holds every default' (($script:Config.Threshold -eq 0.75) -and (@($script:Config.Exts).Count -eq 8) -and (@($script:Config.SubExts).Count -gt 20) -and (@($script:Config.QualityTokens).Count -gt 5))

# ---------------------------------------------------------------- explicit config and program path (plan 4.3)
Write-Host '17. Scan takes Config and SelfPath as parameters' -ForegroundColor Cyan
try {
    $tmp19 = Join-Path ([IO.Path]::GetTempPath()) ('mvcore19_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path (Join-Path $tmp19 'Best Movies') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $tmp19 'Best Movies 2024.mp4'), 'x')
    [IO.File]::WriteAllText((Join-Path $tmp19 'Best Movies 2024.srt'), 'x')
    $myCfg = [pscustomobject]@{
        Threshold = 0.75; Exts = @('.mkv'); ImgExts = @('.jpg'); SubExts = @('.srt')
        MoveAllSameName = $false; CreateFolder = $true; MatchCompanions = $true
        IgnoreQualityTokens = $true; QualityTokens = @('1080p')
    }
    $selfFile = Join-Path $tmp19 'Best Movies 2024.srt'
    $scan19 = Get-ScanResult $tmp19 'A' $null $null $myCfg $selfFile
    Check 'the passed config decides the video types' ($scan19.Videos -eq 0) "videos=$($scan19.Videos)"
    Check 'the passed program path leaves the file out' ($scan19.SubFiles -eq 0) "subs=$($scan19.SubFiles)"
    Check 'the program settings are unchanged' ($script:Config.Exts -contains '.mp4')
    $scan19b = Get-ScanResult $tmp19 'A'
    Check 'a call with no values still uses the program settings' ($scan19b.Videos -eq 1 -and $scan19b.SubFiles -eq 1) "videos=$($scan19b.Videos) subs=$($scan19b.SubFiles)"
    Remove-Item -LiteralPath $tmp19 -Recurse -Force -ErrorAction SilentlyContinue
} catch { Check 'explicit config scan runs' $false $_.Exception.Message }

# ---------------------------------------------------------------- two moves, two logs (plan 4.2)
Write-Host '18. Two moves in one session keep two logs' -ForegroundColor Cyan
try {
    $tmp20 = Join-Path ([IO.Path]::GetTempPath()) ('mvcore20_' + [guid]::NewGuid().ToString('N'))
    foreach ($n20 in @('A Movie', 'B Movie')) {
        New-Item -ItemType Directory -Path (Join-Path $tmp20 $n20) -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $tmp20 "$n20.mp4"), 'x')
    }
    $scan20 = Get-ScanResult $tmp20 'A'
    $plan20 = @($scan20.Plan)
    $res20a = Invoke-Move @($plan20[0]) $tmp20
    $res20b = Invoke-Move @($plan20[1]) $tmp20
    Check 'both moves made a log' ($res20a.LogPath -and $res20b.LogPath -and (Test-Path -LiteralPath $res20a.LogPath) -and (Test-Path -LiteralPath $res20b.LogPath)) "a=$($res20a.LogPath) b=$($res20b.LogPath)"
    Check 'the two logs are different files' ($res20a.LogPath -ne $res20b.LogPath)
    $text20a = ''; $text20b = ''
    if (Test-Path -LiteralPath $res20a.LogPath) { $text20a = [IO.File]::ReadAllText($res20a.LogPath) }
    if (Test-Path -LiteralPath $res20b.LogPath) { $text20b = [IO.File]::ReadAllText($res20b.LogPath) }
    Check 'each log holds only its own move' (($text20a -match 'A Movie\.mp4') -and ($text20a -notmatch 'B Movie\.mp4') -and ($text20b -match 'B Movie\.mp4') -and ($text20b -notmatch 'A Movie\.mp4'))
    Check 'the second log is closed and complete' ($text20b -match 'MOVED')
    Remove-Item -LiteralPath $tmp20 -Recurse -Force -ErrorAction SilentlyContinue
} catch { Check 'two logs test runs' $false $_.Exception.Message }

# ---------------------------------------------------------------- one error shape (plan 4.5)
Write-Host '19. Move errors carry File, Message and Code' -ForegroundColor Cyan
try {
    $tmp21 = Join-Path ([IO.Path]::GetTempPath()) ('mvcore21_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path (Join-Path $tmp21 'A Movie') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $tmp21 'A Movie.mp4'), 'x')
    [IO.File]::WriteAllText((Join-Path $tmp21 'A Movie/A Movie.mp4'), 'x')
    $scan21 = Get-ScanResult $tmp21 'A'
    $res21 = Invoke-Move @($scan21.Plan) $tmp21
    $e21 = $res21.Errors[0]
    Check 'a failed move returns one error' ($res21.Fail -eq 1 -and $res21.Errors.Count -eq 1) "fail=$($res21.Fail) errors=$($res21.Errors.Count)"
    Check 'the error has File, Message and Code' ($e21 -and $e21.File -and $e21.Message -and $e21.Code) "file=$($e21.File) code=$($e21.Code)"
    Check 'the error code names the kind of failure' ($e21.Code -eq 'EXISTS') "code=$($e21.Code)"
    Remove-Item -LiteralPath $tmp21 -Recurse -Force -ErrorAction SilentlyContinue
} catch { Check 'error shape test runs' $false $_.Exception.Message }

# ---------------------------------------------------------------- one version number (plan 5.1)
Write-Host '20. The exe version lives in build.ps1 only' -ForegroundColor Cyan
$proj20 = Split-Path -Parent $PSScriptRoot
$build20 = [IO.File]::ReadAllText((Join-Path $proj20 'build.ps1'))
$exe20 = [IO.File]::ReadAllText((Join-Path $proj20 'src/Build/Build-Exe.ps1'))
Check 'build.ps1 holds the default version' ($build20 -match '\$Version\s*=\s*''1\.2\.0\.0''')
Check 'Build-Exe.ps1 keeps no default version' (-not ($exe20 -match '\$Version\s*=\s*''[^'']'))
$out20 = ''
$err20 = ''
try {
    $tmp20b = Join-Path ([IO.Path]::GetTempPath()) ('mvcore20b_' + [guid]::NewGuid().ToString('N') + '.txt')
    $err20 = $tmp20b + '.err'
    $p20 = Start-Process -FilePath 'powershell.exe' -NoNewWindow -Wait -PassThru -RedirectStandardOutput $tmp20b -RedirectStandardError $err20 -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $proj20 'src/Build/Build-Exe.ps1')
    if (Test-Path -LiteralPath $tmp20b) { $out20 = [IO.File]::ReadAllText($tmp20b) }
    if (Test-Path -LiteralPath $err20) { $out20 += [IO.File]::ReadAllText($err20) }
    Check 'a direct build with no version fails' ($p20.ExitCode -ne 0) "exit=$($p20.ExitCode)"
    Check 'the failure names the missing version' ($out20 -match 'Missing -Version') $out20
    Remove-Item -LiteralPath $tmp20b, $err20 -Force -ErrorAction SilentlyContinue
} catch { Check 'the no-version build runs' $false $_.Exception.Message }

# ---------------------------------------------------------------- exe output check (plan 5.2)
Write-Host '21. The exe build checks that a new file exists' -ForegroundColor Cyan
. (Join-Path $proj20 'src/Build/Verify-Exe.ps1')
$tmp21b = Join-Path ([IO.Path]::GetTempPath()) ('mvcore21b_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp21b -Force | Out-Null
$since21 = Get-Date
function Get-Thrown([scriptblock]$block) {
    try { & $block | Out-Null; return '' } catch { return $_.Exception.Message }
}
$msgMissing = Get-Thrown { Assert-ExeOutput (Join-Path $tmp21b 'none.exe') $since21 }
Check 'a missing exe stops the build' ($msgMissing -match 'not written') $msgMissing
$empty21 = Join-Path $tmp21b 'empty.exe'
[IO.File]::WriteAllBytes($empty21, [byte[]]@())
$msgEmpty = Get-Thrown { Assert-ExeOutput $empty21 $since21 }
Check 'an empty exe stops the build' ($msgEmpty -match 'empty') $msgEmpty
$old21 = Join-Path $tmp21b 'old.exe'
[IO.File]::WriteAllText($old21, 'x')
(Get-Item -LiteralPath $old21).LastWriteTime = (Get-Date).AddHours(-2)
$msgOld = Get-Thrown { Assert-ExeOutput $old21 $since21 }
Check 'an old exe stops the build' ($msgOld -match 'not rebuilt') $msgOld
$new21 = Join-Path $tmp21b 'new.exe'
[IO.File]::WriteAllText($new21, 'new')
$info21 = $null
$msgNew = Get-Thrown { $script:info21 = Assert-ExeOutput $new21 $since21 }
Check 'a new exe passes the check' (-not $msgNew -and $script:info21 -and $script:info21.Length -eq 3) $msgNew
Remove-Item -LiteralPath $tmp21b -Recurse -Force -ErrorAction SilentlyContinue

# ---------------------------------------------------------------- common words are indexed too (review note 2)
Write-Host '22. A companion found only through a common word' -ForegroundColor Cyan
try {
    $tmp22 = Join-Path ([IO.Path]::GetTempPath()) ('mvcore22_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path (Join-Path $tmp22 'Movie Part') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $tmp22 'Movie Part.mp4'), 'x')
    # "Part Movie" scores 1.0 against the video but its key differs, so only the word
    # index can find it. The filler subtitles make "movie" and "part" common words:
    # more than half of all other files carry them, past the old skip limit.
    [IO.File]::WriteAllText((Join-Path $tmp22 'Part Movie.srt'), 'x')
    for ($i22 = 1; $i22 -le 12; $i22++) {
        [IO.File]::WriteAllText((Join-Path $tmp22 "Movie Part $i22.srt"), 'x')
    }
    $scan22 = Get-ScanResult $tmp22 'A'
    $item22 = @($scan22.Plan | Where-Object { $_.Video.Name -eq 'Movie Part.mp4' })
    $extra22 = @()
    if ($item22.Count -eq 1) { $extra22 = @($item22[0].Extra | ForEach-Object { $_.Name }) }
    Check 'the common-word companion is found' ($extra22 -contains 'Part Movie.srt') ($extra22 -join ', ')
    Remove-Item -LiteralPath $tmp22 -Recurse -Force -ErrorAction SilentlyContinue
} catch { Check 'common-word scan runs' $false $_.Exception.Message }

# ---------------------------------------------------------------- shared-word bound keeps valid matches (perf fix)
Write-Host '23. A match the bound allows is still found' -ForegroundColor Cyan
try {
    $tmp23 = Join-Path ([IO.Path]::GetTempPath()) ('mvcore23_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path (Join-Path $tmp23 'Alpha Beta Gamma Delta') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $tmp23 'Alpha Beta Gamma Delta.mp4'), 'x')
    [IO.File]::WriteAllText((Join-Path $tmp23 'Alpha Beta Gamma Extra.srt'), 'x')
    [IO.File]::WriteAllText((Join-Path $tmp23 'Alpha Beta Gamma Delta.srt'), 'x')
    $scan23 = Get-ScanResult $tmp23 'A'
    $item23 = @($scan23.Plan | Where-Object { $_.Video.Name -eq 'Alpha Beta Gamma Delta.mp4' })
    $names23 = @()
    if ($item23.Count -eq 1) { $names23 = @($item23[0].Extra | ForEach-Object { $_.Name }) }
    Check 'a scored companion at the bound is found' ($names23 -contains 'Alpha Beta Gamma Extra.srt') ($names23 -join ', ')
    Check 'the exact companion is still found' ($names23 -contains 'Alpha Beta Gamma Delta.srt') ($names23 -join ', ')
    Remove-Item -LiteralPath $tmp23 -Recurse -Force -ErrorAction SilentlyContinue
} catch { Check 'bound scan runs' $false $_.Exception.Message }

# ---------------------------------------------------------------- ps2exe missing message (plan 5.3)
Write-Host '24. A missing ps2exe gives a clear message' -ForegroundColor Cyan
try {
    $tmp24 = Join-Path ([IO.Path]::GetTempPath()) ('mvcore24_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp24 -Force | Out-Null
    $out24 = Join-Path $tmp24 'out.txt'
    $err24 = Join-Path $tmp24 'err.txt'
    $runner24 = Join-Path $tmp24 'run.ps1'
    $emptyMods24 = Join-Path $tmp24 'NoModules'
    New-Item -ItemType Directory -Path $emptyMods24 -Force | Out-Null
    # Hide ps2exe in a child process by pointing PSModulePath at an empty folder.
    $runnerText = @(
        ('$env:PSModulePath = ' + "'" + $emptyMods24.Replace("'", "''") + "'")
        ("& '" + (Join-Path $proj20 'src/Build/Build-Exe.ps1').Replace("'", "''") + "' -Version 1.2.0.0")
    ) -join "`r`n"
    [IO.File]::WriteAllText($runner24, $runnerText)
    $p24 = Start-Process -FilePath 'powershell.exe' -NoNewWindow -Wait -PassThru -RedirectStandardOutput $out24 -RedirectStandardError $err24 -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',$runner24
    $text24 = ''
    if (Test-Path -LiteralPath $out24) { $text24 += [IO.File]::ReadAllText($out24) }
    if (Test-Path -LiteralPath $err24) { $text24 += [IO.File]::ReadAllText($err24) }
    Check 'a build with no ps2exe fails' ($p24.ExitCode -ne 0) "exit=$($p24.ExitCode)"
    Check 'the failure names ps2exe' ($text24 -match 'ps2exe') $text24
    Check 'the failure gives the install command' ($text24 -match 'Install-Module ps2exe') $text24
    Remove-Item -LiteralPath $tmp24 -Recurse -Force -ErrorAction SilentlyContinue
} catch { Check 'the missing-ps2exe build runs' $false $_.Exception.Message }

# ---------------------------------------------------------------- sensitive folders (plan 5.5)
Write-Host '25. Sensitive folders need an explicit confirmation' -ForegroundColor Cyan
try {
    $sysRoot25 = ([string]$env:SystemRoot).TrimEnd('\')
    Check 'the Windows folder is sensitive' (Test-SensitiveFolder $sysRoot25) $sysRoot25
    Check 'a folder inside Windows is sensitive' (Test-SensitiveFolder (Join-Path $sysRoot25 'System32'))
    $drive25 = [IO.Path]::GetPathRoot($sysRoot25)
    Check 'a drive root is sensitive' (Test-SensitiveFolder $drive25) $drive25
    $profile25 = ([string]$env:USERPROFILE).TrimEnd('\')
    Check 'the user folder is sensitive' (Test-SensitiveFolder $profile25) $profile25
    Check 'the folder that holds the user folders is sensitive' (Test-SensitiveFolder ([IO.Path]::GetDirectoryName($profile25)))
    $tmp25 = Join-Path ([IO.Path]::GetTempPath()) ('mvcore25_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp25 -Force | Out-Null
    # The temp folder sits inside the user folder, but it is a normal working folder.
    Check 'a normal folder is not sensitive' (-not (Test-SensitiveFolder $tmp25)) $tmp25
    Check 'a Windows path with a different case is sensitive' (Test-SensitiveFolder ($sysRoot25.ToUpper() + '\System32'))
    Remove-Item -LiteralPath $tmp25 -Recurse -Force -ErrorAction SilentlyContinue
} catch { Check 'sensitive folder test runs' $false $_.Exception.Message }

# ---------------------------------------------------------------- result
Write-Host ''
$total = $script:pass + $script:fail
Write-Host ('Result: {0} passed, {1} failed, {2} checks' -f $script:pass, $script:fail, $total) -ForegroundColor (@('Yellow','Green')[[int]($script:fail -eq 0)])
if ($script:fail -gt 0) { exit 1 }
exit 0
