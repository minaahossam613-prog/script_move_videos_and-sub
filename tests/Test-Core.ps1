# Unit tests for src/Core. They load the files, call one function per case, and use no real files.
# Run:  powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-Core.ps1
$ErrorActionPreference = 'Stop'

$root = Join-Path (Split-Path -Parent $PSScriptRoot) 'src'
. (Join-Path $root 'Core/Config.ps1')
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
Start-Log $tmp7
Write-Log 'probe line'
$logFiles7 = @(Get-ChildItem -LiteralPath $tmp7 -Filter 'move_log_*.txt' -File)
$opened7 = ($logFiles7.Count -eq 1)
Close-Log
$logText7 = ''
if ($opened7) { $logText7 = [IO.File]::ReadAllText($logFiles7[0].FullName) }
Check 'log line is on disk after the first write' ($opened7 -and ($logText7 -match 'probe line')) $logText7
Close-Log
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

# ---------------------------------------------------------------- result
Write-Host ''
$total = $script:pass + $script:fail
Write-Host ('Result: {0} passed, {1} failed, {2} checks' -f $script:pass, $script:fail, $total) -ForegroundColor (@('Yellow','Green')[[int]($script:fail -eq 0)])
if ($script:fail -gt 0) { exit 1 }
exit 0
