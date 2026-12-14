# Unit tests for src/Core. They load the files, call one function per case, and use no real files.
# Run:  powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-Core.ps1
$ErrorActionPreference = 'Stop'

$root = Join-Path (Split-Path -Parent $PSScriptRoot) 'src'
. (Join-Path $root 'Core/Config.ps1')
. (Join-Path $root 'Core/Names.ps1')
. (Join-Path $root 'Core/Match.ps1')
. (Join-Path $root 'Core/Move.ps1')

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

# ---------------------------------------------------------------- long path
Write-Host '5. Long paths' -ForegroundColor Cyan
Check 'a local path gets the \\?\ prefix' ((Get-LongPath 'C:\Videos\a.mp4') -eq '\\?\C:\Videos\a.mp4')
Check 'a UNC path gets the \\?\UNC prefix' ((Get-LongPath '\\server\share\a.mp4') -eq '\\?\UNC\server\share\a.mp4')
Check 'a prefixed path stays the same' ((Get-LongPath '\\?\C:\a.mp4') -eq '\\?\C:\a.mp4')

# ---------------------------------------------------------------- result
Write-Host ''
$total = $script:pass + $script:fail
Write-Host ('Result: {0} passed, {1} failed, {2} checks' -f $script:pass, $script:fail, $total) -ForegroundColor (@('Yellow','Green')[[int]($script:fail -eq 0)])
if ($script:fail -gt 0) { exit 1 }
exit 0
