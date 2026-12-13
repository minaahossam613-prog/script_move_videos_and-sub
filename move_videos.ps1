# ---- path setup: the folder that holds the script or the exe ----
$scriptPath = $MyInvocation.MyCommand.Path
if (-not $scriptPath) { $scriptPath = $MyInvocation.MyCommand.Definition }
if ($scriptPath -and (Test-Path -LiteralPath $scriptPath -PathType Leaf)) {
    $env:BATDIR  = Split-Path -Parent $scriptPath                       # folder the script or exe sits in
    $env:BATFILE = $scriptPath                                          # the script itself (never moved)
}
elseif ($env:BATDIR -and $env:BATFILE) {
    # started by the .bat, which already set both values
}
else {
    $env:BATDIR  = [AppDomain]::CurrentDomain.BaseDirectory                       # folder the exe sits in
    $env:BATFILE = [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName  # the exe itself (never moved)
}
try { cmd /c "mode con cols=100 lines=45" | Out-Null } catch {}
$ErrorActionPreference = 'Stop'
try {
[Console]::OutputEncoding = [Text.Encoding]::UTF8

# True only when a real console is attached. Redirected output has no cursor and no keys.
$hasConsole = $false
try { $null = [Console]::KeyAvailable; $null = [Console]::SetCursorPosition(0, 0); $hasConsole = $true } catch { $hasConsole = $false }
$consoleWidth = 0
if ($hasConsole) { try { $consoleWidth = [Console]::WindowWidth } catch { $consoleWidth = 0 } }

# ================= Banner: wide ASCII art, color changes every second, runs non-stop =================
$art = @'
##     ## #### ##    ##    ###       ##     ##  #######   ######   ######     ###    ##     ##
###   ###  ##  ###   ##   ## ##      ##     ## ##     ## ##    ## ##    ##   ## ##   ###   ###
#### ####  ##  ####  ##  ##   ##     ##     ## ##     ## ##       ##        ##   ##  #### ####
## ### ##  ##  ## ## ## ##     ##    ######### ##     ##  ######   ######  ##     ## ## ### ##
##     ##  ##  ##  #### #########    ##     ## ##     ##       ##       ## ######### ##     ##
##     ##  ##  ##   ### ##     ##    ##     ## ##     ## ##    ## ##    ## ##     ## ##     ##
##     ## #### ##    ## ##     ##    ##     ##  #######   ######   ######  ##     ## ##     ##
'@

$colors = 'Red','Yellow','Green','Cyan','Blue','Magenta','White'
$global:ci = 0
$bannerWidth = 95   # the art needs this many columns
$showBanner = $hasConsole -and ($consoleWidth -ge $bannerWidth)
$bannerRows = 8     # 7 lines of art + 1 blank line
if (-not $showBanner) { $bannerRows = 2 }   # one short title line + 1 blank line
$perPage = 10       # how many matches are shown per page

function Draw-Banner {
    if (-not $hasConsole) { return }
    $l = [Console]::CursorLeft; $t = [Console]::CursorTop
    [Console]::SetCursorPosition(0, 0)
    if ($showBanner) {
        Write-Host $art -ForegroundColor $colors[$global:ci % $colors.Count]
    } else {
        Write-Host 'MOVE VIDEOS AND SUBTITLES' -ForegroundColor $colors[$global:ci % $colors.Count]
        Write-Host ''
    }
    [Console]::SetCursorPosition($l, $t)
}

function Clear-Screen {
    if ($hasConsole) { try { Clear-Host } catch {} }
}

# Waits for one key press while the banner keeps changing color every second
function Wait-Key {
    if (-not $hasConsole) {
        $line = Read-Host
        if (-not $line) { return [pscustomobject]@{ Key = 'Enter' } }
        return [pscustomobject]@{ Key = $line.Substring(0, 1).ToUpper() }
    }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $last = -1
    while ($true) {
        $sec = [int][math]::Floor($sw.Elapsed.TotalSeconds)
        if ($sec -ne $last) { $last = $sec; $global:ci++; Draw-Banner }
        if ([Console]::KeyAvailable) { return [Console]::ReadKey($true) }
        Start-Sleep -Milliseconds 100
    }
}

# Reads a typed line (finish with Enter) while the banner keeps animating
function Read-LineAnim {
    if (-not $hasConsole) { return (Read-Host) }
    $buf = ''
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $last = -1
    while ($true) {
        $sec = [int][math]::Floor($sw.Elapsed.TotalSeconds)
        if ($sec -ne $last) { $last = $sec; $global:ci++; Draw-Banner }
        if ([Console]::KeyAvailable) {
            $k = [Console]::ReadKey($true)
            if ($k.Key -eq 'Enter') { Write-Host ''; return $buf }
            elseif ($k.Key -eq 'Backspace') {
                if ($buf.Length -gt 0) { $buf = $buf.Substring(0, $buf.Length - 1); Write-Host "`b `b" -NoNewline }
            }
            else {
                $c = $k.KeyChar
                # Arabic keyboard layout: use the physical English letter instead (so A / Q / F / B still work)
                if ([int]$c -gt 127 -and $k.Key.ToString() -match '^[A-Z]$') { $c = [char]$k.Key.ToString() }
                if (-not [char]::IsControl($c)) { $buf += $c; Write-Host $c -NoNewline }
            }
        }
        Start-Sleep -Milliseconds 50
    }
}

# Converts Arabic-Indic digits and the Arabic comma to normal ones
function Normalize-Input([string]$s) {
    $sb = New-Object Text.StringBuilder
    foreach ($c in $s.ToCharArray()) {
        $n = [int]$c
        if ($n -ge 0x0660 -and $n -le 0x0669)     { [void]$sb.Append([char]($n - 0x0660 + 48)) }
        elseif ($n -ge 0x06F0 -and $n -le 0x06F9) { [void]$sb.Append([char]($n - 0x06F0 + 48)) }
        elseif ($n -eq 0x060C)                    { [void]$sb.Append(',') }
        else                                      { [void]$sb.Append($c) }
    }
    $sb.ToString()
}

# Turns "1,3,5-7" into a list of numbers; returns $null if anything is invalid
function Parse-Selection([string]$s, [int]$max) {
    $set = New-Object 'System.Collections.Generic.SortedSet[int]'
    foreach ($part in @($s -split '[,\s]+' | Where-Object { $_ })) {
        if ($part -match '^(\d+)-(\d+)$') {
            $a = [int]$Matches[1]; $b = [int]$Matches[2]
            if ($a -gt $b) { $a, $b = $b, $a }
            if ($a -lt 1 -or $b -gt $max) { return $null }
            foreach ($x in $a..$b) { [void]$set.Add($x) }
        }
        elseif ($part -match '^\d+$') {
            $x = [int]$part
            if ($x -lt 1 -or $x -gt $max) { return $null }
            [void]$set.Add($x)
        }
        else { return $null }
    }
    if ($set.Count -eq 0) { return $null }
    return ,@($set)
}

function Cut([string]$s, [int]$n) { if ($s.Length -gt $n) { $s.Substring(0, $n - 3) + '...' } else { $s } }

# ================= Step 1: choose which file names to read =================
Clear-Screen
Draw-Banner
if ($hasConsole) { [Console]::SetCursorPosition(0, $bannerRows) }
Write-Host "Which video names should be read?" -ForegroundColor Cyan
Write-Host "  [A] All languages - Arabic and others   (default, press Enter)"
Write-Host "  [R] Arabic names only"
Write-Host "  [E] English and other non-Arabic names"
Write-Host "`nPress a key: " -NoNewline
do { $k = Wait-Key } while ($k.Key -ne 'Enter' -and $k.Key -ne 'A' -and $k.Key -ne 'R' -and $k.Key -ne 'E')
$mode = 'A'
if ($k.Key -eq 'R') { $mode = 'R' } elseif ($k.Key -eq 'E') { $mode = 'E' }
$modeName = @{ A = 'All languages'; R = 'Arabic only'; E = 'Non-Arabic only' }[$mode]

function Test-Lang([string]$name) {
    if ($mode -eq 'R') { return ($name -match '\p{IsArabic}') }
    # English: any name without Arabic letters (Cyrillic, Chinese and others also pass)
    if ($mode -eq 'E') { return ($name -notmatch '\p{IsArabic}') }
    return $true
}

# ================= Step 2: scan =================
$Path = $env:BATDIR
if ($Path -and $Path.Length -gt 3) { $Path = $Path.TrimEnd('\') }
if ($Path) { $Path = [IO.Path]::GetFullPath($Path) }
$Threshold = 0.75    # 1.0 = every word of the shorter name must be in the other name
$exts      = '.mp4','.mkv','.avi','.mov','.wmv','.flv','.webm','.m4v'

# Files that share the video's name (video.srt, video.ar.srt, video.en.forced.vtt ...) move together with it.
# $MoveAllSameName = $true  -> ANY file with the same name moves too (subtitles, .nfo, thumbnails ...)
# $MoveAllSameName = $false -> only subtitle files (all formats below) move with the video
$MoveAllSameName = $false
$subExts   = '.srt','.vtt','.ass','.ssa','.sub','.idx','.sup','.smi','.sami','.sbv','.ttml','.dfxp','.xml','.stl','.usf','.mpl','.jss','.aqt','.rt','.pjs','.lrc','.scc','.cap','.itt','.tt','.ytt','.srv1','.srv2','.srv3','.json3','.txt','.psb','.ssf','.mks','.vtt2'

# Unifies Arabic letter variants and removes diacritics (uses \u codes so the file encoding never matters)
function Normalize-Text([string]$s) {
    $s = $s.ToLower()
    $s = $s -replace '[\u064B-\u065F\u0670\u0640]', ''
    $s = $s -replace '[\u0623\u0625\u0622]', [string][char]0x0627   # alef variants -> alef
    $s = $s -replace '\u0629', [string][char]0x0647                 # teh marbuta -> heh
    $s = $s -replace '\u0649', [string][char]0x064A                 # alef maksura -> yeh
    $s
}

function Get-Tokens([string]$s) {
    [regex]::Matches((Normalize-Text $s), '[\p{L}\p{N}]+') | ForEach-Object { $_.Value } | Select-Object -Unique
}

# Match score: half precision (words of the video found in the folder),
# half coverage (words of the folder found in the video). A short folder name alone can not reach 100%.
function Get-MatchScore($videoTokens, $folderTokens) {
    if ($folderTokens.Count -eq 0 -or $videoTokens.Count -eq 0) { return 0 }
    $inter = @($videoTokens | Where-Object { $folderTokens -contains $_ }).Count
    if ($inter -eq 0) { return 0 }
    $precision = $inter / $videoTokens.Count
    $coverage  = $inter / $folderTokens.Count
    return (($precision + $coverage) / 2)
}

$folders   = @(Get-ChildItem -LiteralPath $Path -Directory)
$folderTok = @{}
foreach ($f in $folders) { $folderTok[$f.FullName] = @(Get-Tokens $f.Name) }

$allVideos = @(Get-ChildItem -LiteralPath $Path -File | Where-Object { $exts -contains $_.Extension.ToLower() })
$videos    = @($allVideos | Where-Object { Test-Lang $_.BaseName })
$others    = @(Get-ChildItem -LiteralPath $Path -File | Where-Object { $exts -notcontains $_.Extension.ToLower() -and $_.FullName -ne $env:BATFILE })

# Comparable "key" of a name: normalized words only (ignores punctuation, case, Arabic letter variants)
function Get-Key([string]$s) {
    ([regex]::Matches((Normalize-Text $s), '[\p{L}\p{N}]+') | ForEach-Object { $_.Value }) -join ' '
}

# Every video name a file could belong to: its name without extension,
# and the same minus up to 2 trailing language tags  (Video.en.forced.srt -> Video.en.forced / Video.en / Video)
function Get-Stems([string]$fileName) {
    $stem = [IO.Path]::GetFileNameWithoutExtension($fileName)
    $list = @($stem)
    for ($i = 0; $i -lt 2; $i++) {
        $dot = $stem.LastIndexOf('.')
        if ($dot -lt 1) { break }
        $tail = $stem.Substring($dot + 1)
        if ($tail.Length -gt 12 -or $tail -match '\s') { break }
        $stem = $stem.Substring(0, $dot)
        $list += $stem
    }
    $list
}

$othersInfo = @($others | ForEach-Object {
    [pscustomobject]@{ File = $_; Keys = @(Get-Stems $_.Name | ForEach-Object { Get-Key $_ } | Where-Object { $_ }) }
})

# Finds the files that belong to a video: same name (+ optional language tags) + any extension
function Get-Companions($video) {
    $key = Get-Key $video.BaseName
    if (-not $key) { return @() }
    @($othersInfo | Where-Object {
        ($MoveAllSameName -or ($subExts -contains $_.File.Extension.ToLower())) -and ($_.Keys -contains $key)
    } | ForEach-Object { $_.File })
}
$skipped   = $allVideos.Count - $videos.Count

$plan = @(); $noMatch = @()
foreach ($v in $videos) {
    $vt = @(Get-Tokens $v.BaseName)
    $best = $null; $bestScore = 0; $bestLen = 0
    foreach ($f in $folders) {
        $ft = $folderTok[$f.FullName]
        $score = Get-MatchScore $vt $ft
        if ($score -eq 0) { continue }
        # On a tie, prefer the more specific folder (more words in its name)
        if ($score -gt $bestScore -or ($score -eq $bestScore -and $ft.Count -gt $bestLen)) {
            $bestScore = $score; $best = $f; $bestLen = $ft.Count
        }
    }
    if ($best -and $bestScore -ge $Threshold) {
        $plan += [pscustomobject]@{ Video = $v; Folder = $best; Score = [math]::Round($bestScore * 100); Extra = @(Get-Companions $v); IsSub = $false }
    } else {
        $noMatch += $v.Name
    }
}

# ---- Subtitles left behind in the main folder without their video (e.g. the video was moved in an earlier run) ----
$moving = New-Object 'System.Collections.Generic.HashSet[string]'
foreach ($p in $plan) { foreach ($e in $p.Extra) { [void]$moving.Add($e.FullName) } }

$orphanExts = @($subExts | Where-Object { $_ -ne '.txt' -and $_ -ne '.xml' -and $_ -ne '.json3' })
$orphans = @($others | Where-Object { $orphanExts -contains $_.Extension.ToLower() -and -not $moving.Contains($_.FullName) })
if ($orphans.Count -gt 0) {
    # every video that is already in place: name -> the exact directory that holds it (main folder included)
    $inFolders = @{}
    foreach ($f in $folders) {
        Get-ChildItem -LiteralPath $f.FullName -File -Recurse -ErrorAction SilentlyContinue |
            Where-Object { $exts -contains $_.Extension.ToLower() } |
            ForEach-Object { $k = Get-Key $_.BaseName; if ($k -and -not $inFolders.ContainsKey($k)) { $inFolders[$k] = $_.Directory } }
    }
    foreach ($v in $allVideos) {
        $k = Get-Key $v.BaseName
        if ($k -and -not $inFolders.ContainsKey($k)) { $inFolders[$k] = $v.Directory }
    }
    foreach ($o in $orphans) {
        if (-not (Test-Lang ([IO.Path]::GetFileNameWithoutExtension($o.Name)))) { continue }
        $dest = $null
        foreach ($stem in (Get-Stems $o.Name)) {
            $k = Get-Key $stem
            if ($k -and $inFolders.ContainsKey($k)) { $dest = $inFolders[$k]; break }
        }
        # No video anywhere: leave the subtitle alone. A subtitle never moves without its video.
        if (-not $dest) { continue }
        # The video is still in the main folder: leave the subtitle beside it.
        if ($dest.FullName.TrimEnd('\') -eq $Path.TrimEnd('\')) { continue }
        $plan += [pscustomobject]@{ Video = $o; Folder = $dest; Score = 100; Extra = @(); IsSub = $true }
        [void]$moving.Add($o.FullName)
    }
}

# Subtitle report (shown on screen)
$subFiles      = @($others | Where-Object { $subExts -contains $_.Extension.ToLower() })
$subUnmatched  = @($subFiles | Where-Object { -not $moving.Contains($_.FullName) })
$subWillMove   = $subFiles.Count - $subUnmatched.Count

# ================= Step 3: screen =================
function Show-Plan([int]$pg) {
    Clear-Screen
    Draw-Banner
    if ($hasConsole) { [Console]::SetCursorPosition(0, $bannerRows) }
    Write-Host "Filter: $modeName   |   Videos read: $($videos.Count)   |   Skipped by filter: $skipped" -ForegroundColor Cyan
    foreach ($n in ($noMatch | Select-Object -First 3)) { Write-Host ("No matching folder: " + (Cut $n 70)) -ForegroundColor DarkGray }
    if ($noMatch.Count -gt 3) { Write-Host "... and $($noMatch.Count - 3) more without a folder" -ForegroundColor DarkGray }
    Write-Host "Subtitle files found: $($subFiles.Count)   |   will move: $subWillMove   |   not matched: $($subUnmatched.Count)" -ForegroundColor Cyan
    foreach ($n in ($subUnmatched | Select-Object -First 3)) { Write-Host ("No video/folder for subtitle: " + (Cut $n.Name 60)) -ForegroundColor DarkGray }
    if ($plan.Count -eq 0) { return }
    $pages = [int][math]::Ceiling($plan.Count / $perPage)
    Write-Host "`nMatches found (page $($pg + 1) of $pages)   [+N = subtitle / same-name files moving with the video]:" -ForegroundColor Cyan
    $start = $pg * $perPage
    $end   = [math]::Min($start + $perPage, $plan.Count) - 1
    for ($i = $start; $i -le $end; $i++) {
        $p = $plan[$i]
        $x = ''; if ($p.IsSub) { $x = ' [sub only]' } elseif ($p.Extra.Count -gt 0) { $x = " +$($p.Extra.Count)" }
        Write-Host ("{0,3}. [{1}%] {2}  ->  {3}{4}" -f ($i + 1), $p.Score, (Cut $p.Video.Name 36), (Cut $p.Folder.Name 36), $x) -ForegroundColor Yellow
    }
}

# ================= Step 4: choose what to move =================
$toMove = @()
if ($plan.Count -eq 0) {
    Show-Plan 0
    Write-Host "`nNothing to move." -ForegroundColor Yellow
}
elseif ($plan.Count -eq 1) {
    Show-Plan 0
    Write-Host "`nMove it? (Y/N): " -NoNewline
    do { $k = Wait-Key } while ($k.Key -ne 'Y' -and $k.Key -ne 'N')
    Write-Host $k.Key
    if ($k.Key -eq 'Y') { $toMove = @($plan[0]) }
}
else {
    $pages = [int][math]::Ceiling($plan.Count / $perPage)
    $page = 0; $msg = ''; $done = $false
    while (-not $done) {
        Show-Plan $page
        Write-Host "`nType the numbers to move, e.g.  1,3,5   or   2-4   (Arabic digits work too)"
        $help = "A = move ALL    Q = cancel"
        if ($pages -gt 1) { $help += "    F = next page    B = previous page" }
        Write-Host $help -ForegroundColor DarkGray
        if ($msg) { Write-Host $msg -ForegroundColor Red; $msg = '' }
        Write-Host "Your choice: " -NoNewline
        $in = (Normalize-Input (Read-LineAnim)).Trim().ToUpper()
        if ($in -eq 'A') { $toMove = $plan; $done = $true }
        elseif ($in -eq 'Q' -or $in -eq 'N') { $done = $true }
        elseif ($in -eq 'F' -and $pages -gt 1) { $page = ($page + 1) % $pages }
        elseif ($in -eq 'B' -and $pages -gt 1) { $page = ($page - 1 + $pages) % $pages }
        else {
            $sel = Parse-Selection $in $plan.Count
            if ($null -eq $sel) { $msg = "Invalid input. Use numbers from 1 to $($plan.Count), like 1,3 or 2-4." }
            else { $toMove = @($sel | ForEach-Object { $plan[$_ - 1] }); $done = $true }
        }
    }
}

# ================= Step 5: move (works with long paths, over 260 characters) =================
# Adds the \\?\ prefix so Windows skips the 260-character limit
function Get-LongPath([string]$p) {
    if ($p.StartsWith('\\?\')) { return $p }
    if ($p.StartsWith('\\'))   { return '\\?\UNC\' + $p.Substring(2) }   # network path
    return '\\?\' + $p
}

# Moves a file with the Windows API directly (MoveFileEx), so .NET's path checks can't reject
# names with unusual characters (Cyrillic, long names, etc.) and the 260-character limit doesn't apply
if (-not ('Win32.Native' -as [type])) {
    Add-Type -Namespace Win32 -Name Native -MemberDefinition @'
[DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
public static extern bool MoveFileExW(string lpExistingFileName, string lpNewFileName, uint dwFlags);
[DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
public static extern uint GetFileAttributesW(string lpFileName);
'@
}

function Move-Long($file, $folder) {
    $dst  = $folder.FullName.TrimEnd('\') + '\' + $file.Name
    $lsrc = Get-LongPath $file.FullName
    $ldst = Get-LongPath $dst
    if ([Win32.Native]::GetFileAttributesW($ldst) -ne [uint32]::MaxValue) {
        throw "File already exists in the target folder: '$($file.Name)' -> '$($folder.FullName)'"
    }
    # flag 2 = allow moving between different drives
    if (-not [Win32.Native]::MoveFileExW($lsrc, $ldst, 2)) {
        $code = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        throw ((New-Object ComponentModel.Win32Exception $code).Message + " (code $code)")
    }
}

# ---- undo log: one line per moved or failed file, written next to the script ----
$logPath = $null
function Get-LogPath {
    if (-not $script:logPath) {
        $script:logPath = Join-Path $Path ('move_log_' + (Get-Date -Format 'yyyyMMdd_HHmmss') + '.txt')
        try { Add-Content -LiteralPath $script:logPath -Value ("Move log - " + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')) -Encoding UTF8 } catch {}
    }
    $script:logPath
}
function Write-Log([string]$line) {
    $p = Get-LogPath
    try { Add-Content -LiteralPath $p -Value $line -Encoding UTF8 } catch {}
}

if ($toMove.Count -gt 0) {
    Write-Host ""
    $ok = 0; $fail = 0; $extraOk = 0; $extraFail = 0
    foreach ($p in $toMove) {
        try {
            Move-Long $p.Video $p.Folder
            Write-Log ("MOVED  " + $p.Video.FullName + "  ->  " + $p.Folder.FullName)
            if ($p.IsSub) { $extraOk++ } else { $ok++ }
        } catch {
            if ($p.IsSub) { $extraFail++ } else { $fail++ }
            $msg = $_.Exception.Message
            if ($_.Exception.InnerException) { $msg = $_.Exception.InnerException.Message }
            Write-Host "Failed: $($p.Video.Name) - $msg" -ForegroundColor Red
            Write-Log ("FAILED " + $p.Video.FullName + "  ->  " + $p.Folder.FullName + "  :  " + $msg)
            if ($p.Extra.Count -gt 0) { Write-Host "  Its $($p.Extra.Count) subtitle/extra file(s) stayed beside it." -ForegroundColor DarkGray }
            continue   # video not moved, so keep its subtitles beside it
        }
        foreach ($e in $p.Extra) {
            try {
                Move-Long $e $p.Folder
                Write-Log ("MOVED  " + $e.FullName + "  ->  " + $p.Folder.FullName)
                $extraOk++
            }
            catch {
                $extraFail++
                $msg = $_.Exception.Message
                if ($_.Exception.InnerException) { $msg = $_.Exception.InnerException.Message }
                Write-Host "Failed (extra file): $($e.Name) - $msg" -ForegroundColor Red
                Write-Log ("FAILED " + $e.FullName + "  ->  " + $p.Folder.FullName + "  :  " + $msg)
            }
        }
    }
    Write-Host "`nDone. Videos moved: $ok  Failed: $fail   |   Subtitle/extra files moved: $extraOk  Failed: $extraFail" -ForegroundColor Green
    if ($logPath) { Write-Host "Log file (use it to undo): $logPath" -ForegroundColor DarkGray }
}
elseif ($plan.Count -gt 0) {
    Write-Host "`nCancelled."
}

Write-Host "`nPress any key to close..." -ForegroundColor DarkGray
[void](Wait-Key)

} catch {
    Write-Host "`nError: $($_.Exception.Message)" -ForegroundColor Red
    try { Read-Host "Press Enter to close" } catch {}
}
