# ---- path setup: the folder that holds the script or the exe ----
param(
    [switch]$Console,   # force the text mode (no window)
    [switch]$Gui,       # force the window, also when input or output is redirected
    [switch]$DryRun     # plan 3.7: show the plan and write DRY log lines, move nothing
)
# MyCommand.Path is empty inside a packaged .exe, so the exe folder is used there
$scriptPath = $MyInvocation.MyCommand.Path
# a relative start (".\move_videos.ps1") must still find the real folder
if ($scriptPath -and -not [IO.Path]::IsPathRooted($scriptPath)) {
    try { $scriptPath = [IO.Path]::GetFullPath($scriptPath) } catch { $scriptPath = $null }
}
if ($env:MV_BASEDIR -and $env:MV_SELF) {
    # Plan 5.4: the .bat runs its body from a temp .ps1 in %TEMP%. It passes the real
    # folder and file here, so the temp path is not used.
    $env:BATDIR  = $env:MV_BASEDIR
    $env:BATFILE = $env:MV_SELF
}
elseif ($scriptPath -and (Test-Path -LiteralPath $scriptPath -PathType Leaf)) {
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
# -Console and -Gui work through the environment, because the .bat can not pass parameters
$env:MV_FORCE_CONSOLE = ''
$env:MV_FORCE_GUI = ''
if ($Console) { $env:MV_FORCE_CONSOLE = '1' }
if ($Gui) { $env:MV_FORCE_GUI = '1' }
if (-not $env:MV_DRYRUN) { $env:MV_DRYRUN = '' }
if ($DryRun) { $env:MV_DRYRUN = '1' }
# The console window is sized only when one exists. A window-only .exe has none,
# and starting cmd.exe there would open a console and hang.
if (-not ('Win32.Con' -as [type])) {
    Add-Type -Namespace Win32 -Name Con -MemberDefinition '[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();'
}
try { if ([Win32.Con]::GetConsoleWindow() -ne [IntPtr]::Zero) { cmd /c "mode con cols=100 lines=45" | Out-Null } } catch {}

$ErrorActionPreference = 'Stop'
try {
# ================= Settings =================
# The default values of this build. The window can change them, and the next Scan uses them.
# Plan 4.1: the defaults live only in this object. There are no loose variables to keep in step.
# A function reads $script:Config at call time, so a change in the window takes effect at the next Scan.
$script:Config = [pscustomobject]@{
    # 1.0 = every word of the shorter name must be in the other name
    Threshold       = 0.75
    Exts            = @('.mp4', '.mkv', '.avi', '.mov', '.wmv', '.flv', '.webm', '.m4v')
    # $true  -> ANY file with the same name moves too (subtitles, .nfo, thumbnails ...)
    # $false -> only subtitle files (all formats below) move with the video
    MoveAllSameName = $false
    # $true -> a video with no matching folder gets a new folder named after it
    CreateFolder    = $true
    # $true -> a subtitle or a picture also moves when its name reaches the score
    # $false -> only an exact name (with up to two language tags) moves a file
    MatchCompanions = $true
    ImgExts         = @('.jpg', '.jpeg', '.png', '.webp', '.bmp', '.gif', '.tif', '.tiff')
    SubExts         = @('.srt', '.vtt', '.ass', '.ssa', '.sub', '.idx', '.sup', '.smi', '.sami', '.sbv', '.ttml', '.dfxp', '.xml', '.stl', '.usf', '.mpl', '.jss', '.aqt', '.rt', '.pjs', '.lrc', '.scc', '.cap', '.itt', '.tt', '.ytt', '.srv1', '.srv2', '.srv3', '.json3', '.txt', '.psb', '.ssf', '.mks', '.vtt2')
    # Quality tokens and years are left out of the match score (plan 2.1).
    # Set IgnoreQualityTokens to $false to score them again. The year stays in a new folder name either way.
    IgnoreQualityTokens = $true
    QualityTokens   = @('480p', '720p', '1080p', '2160p', '4k', 'x264', 'x265', 'hevc', 'hdr', 'webrip', 'bluray', 'dvdrip')
}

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

# Words for the match score only (plan 2.1). Quality tokens (1080p, x264 ...) and years
# (1900-2099) are left out when $script:Config.IgnoreQualityTokens is on, so a name like
# "The.Movie.2024.1080p.x264.mp4" scores like "The Movie". When the setting is off, or
# when nothing but skipped words remains, the full word list is returned unchanged.
function Get-ScoreTokens([string]$s) {
    $t = @(Get-Tokens $s)
    $c = $script:Config
    if (-not $c -or -not $c.IgnoreQualityTokens) { return $t }
    $drop = @($c.QualityTokens)
    $kept = @($t | Where-Object {
        $w = $_
        if ($drop -contains $w) { $false }
        elseif ($w -match '^\d{4}$') { $n = [int]$w; ($n -lt 1900 -or $n -gt 2099) }
        else { $true }
    })
    if ($kept.Count -eq 0) { return $t }
    return $kept
}

# Comparable "key" of a name: normalized words only (ignores punctuation, case, Arabic letter variants)
function Get-Key([string]$s) {
    ([regex]::Matches((Normalize-Text $s), '[\p{L}\p{N}]+') | ForEach-Object { $_.Value }) -join ' '
}

# Folder name for a video that has no matching folder.
# Drops tags in brackets ([Arabic], (1080p), {x}), turns dots and underscores into spaces,
# removes characters that a folder name can not hold, and keeps the words in their order.
function Get-FolderName([string]$fileName) {
    $name = [IO.Path]::GetFileNameWithoutExtension($fileName)
    $name = $name -replace '\[[^\]]*\]', ' '
    $name = $name -replace '\([^\)]*\)', ' '
    $name = $name -replace '\{[^\}]*\}', ' '
    $name = $name -replace '[._]+', ' '
    $name = $name -replace '[<>:"/\\|?*]', ' '
    $name = $name -replace '\s+', ' '
    $name = $name.Trim(' ', '.', ',', ';', '-', '_')
    if ($name.Length -gt 120) {
        $name = $name.Substring(0, 120)
        $cut = $name.LastIndexOf(' ')
        if ($cut -gt 20) { $name = $name.Substring(0, $cut) }
        $name = $name.TrimEnd(' ', '.', ',', ';', '-', '_')
    }
    if (-not $name) { $name = 'New folder' }
    # Windows reserves these names as devices; a folder can not use them (plan 1.3)
    if ($name -match '^(?i)(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\..*)?$') { $name += '_' }
    $name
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

# Plan 5.5: folders that need an explicit Yes before a scan.
# True for the Windows folder or a folder inside it, a drive root, the user
# profile folder, and the folder that holds the user profiles (C:\Users).
# Normal folders inside the profile (Desktop, Downloads, Temp ...) are not sensitive.
function Test-SensitiveFolder([string]$Path) {
    if (-not $Path) { return $false }
    try { $full = [IO.Path]::GetFullPath($Path).TrimEnd('\', '/') } catch { return $false }
    if ($full -eq '') { return $false }
    $cmp = [StringComparison]::OrdinalIgnoreCase
    $root = [string][IO.Path]::GetPathRoot($full)
    if ($root -and $root.TrimEnd('\', '/').Equals($full, $cmp)) { return $true }   # C: or \\server\share
    $win = [string]$env:SystemRoot
    if ($win) {
        $win = [IO.Path]::GetFullPath($win).TrimEnd('\', '/')
        if ($full.Equals($win, $cmp) -or $full.StartsWith($win + '\', $cmp)) { return $true }
    }
    $profile = [string]$env:USERPROFILE
    if ($profile) {
        $profile = [IO.Path]::GetFullPath($profile).TrimEnd('\', '/')
        if ($full.Equals($profile, $cmp)) { return $true }
        $users = [IO.Path]::GetDirectoryName($profile)
        if ($users -and $full.Equals($users.TrimEnd('\', '/'), $cmp)) { return $true }
    }
    return $false
}

# Match score: half precision (words of the video found in the folder),
# half coverage (words of the folder found in the video). A short folder name alone can not reach 100%.
function Get-MatchScore($videoTokens, $folderTokens) {
    if ($folderTokens.Count -eq 0 -or $videoTokens.Count -eq 0) { return 0 }
    $set = $null
    # A HashSet scores in constant time per word; a plain array scan is slow on big folders (plan 3.1).
    if ($folderTokens -is [System.Collections.Generic.HashSet[string]]) { $set = $folderTokens }
    else {
        $set = New-Object 'System.Collections.Generic.HashSet[string]'
        foreach ($w in $folderTokens) { [void]$set.Add($w) }
    }
    $inter = 0
    foreach ($w in $videoTokens) { if ($set.Contains($w)) { $inter++ } }
    if ($inter -eq 0) { return 0 }
    $precision = $inter / $videoTokens.Count
    $coverage  = $inter / $folderTokens.Count
    return (($precision + $coverage) / 2)
}

function Test-Lang([string]$name, [string]$langMode) {
    if ($langMode -eq 'R') { return ($name -match '\p{IsArabic}') }
    # English: any name without Arabic letters (Cyrillic, Chinese and others also pass)
    if ($langMode -eq 'E') { return ($name -notmatch '\p{IsArabic}') }
    return $true
}

# Finds the files that belong to a video: subtitles and pictures.
# A file belongs to the video when its name equals the video name (with up to two language tags),
# or when its words reach the minimum score of the video name. The second rule catches names
# that carry extra tags, for example: "[Arabic] Best Movies 2024 [site.com].srt".
# Returns scored matches: @{ File; Score } where Score is the companion-vs-video name score
# (1 for an exact name), so the caller can give each file to its single best video.
# Each entry of $othersInfo carries File, Keys, KeyScores, KeyCounts and Ext, computed once
# at the scan start (plan 3.1). Entries without KeyScores (older callers) are handled too.
# Entries from the scan also carry Idx, the entry's position in $othersInfo, which the
# index below uses so candidate gathering needs no string path work per video.
# When $script:CompanionIndex exists (built by the scan, plan 3.1), only its candidates
# are scored: files that share at least one score word. An exact-name file shares its
# words too, so the word index finds it. A file with no shared word scores 0, exactly as
# the full loop decided. While gathering candidates the scan counts, per file, how many
# video words it shares; a file whose score can never reach the threshold from that
# count is not scored at all. The count is an upper bound on the shared words of every
# key of the file, so the skip can never drop a file the full scoring would keep.
function Get-CompanionMatches($video, $othersInfo) {
    $c = $script:Config
    $key = Get-Key $video.BaseName
    if (-not $key) { return @() }
    $vt = @(Get-ScoreTokens $video.BaseName)
    $pool = $othersInfo
    $shared = $null
    $idx = $null
    if ($script:CompanionIndex) { $idx = $script:CompanionIndex }
    if ($idx) {
        $entries = $othersInfo
        if ($idx.PSObject.Properties.Name -contains 'Entries') { $entries = $idx.Entries }
        if ($entries -and $entries.Count -gt 0 -and @($entries[0].PSObject.Properties.Name) -contains 'Idx') {
            $shared = New-Object 'long[]' $entries.Count
            for ($i = 0; $i -lt $shared.Count; $i++) { $shared[$i] = -1 }
            $pool = New-Object 'System.Collections.Generic.List[object]'
            foreach ($w in $vt) {
                if ($idx.ByWord.ContainsKey($w)) {
                    foreach ($pos in $idx.ByWord[$w]) {
                        if ($pos -is [pscustomobject]) { $pos = [int]$pos.Idx }
                        else { $pos = [int]$pos }
                        if ($shared[$pos] -lt 0) { $shared[$pos] = 0; $pool.Add($entries[$pos]) }
                        $shared[$pos]++
                    }
                }
            }
            $pool = $pool.ToArray()
        } else {
            $seenPath = New-Object 'System.Collections.Generic.HashSet[string]'
            $shared = @{}
            $pool = @()
            foreach ($w in $vt) {
                if ($idx.ByWord.ContainsKey($w)) {
                    foreach ($info in $idx.ByWord[$w]) {
                        $path = $info.File.FullName
                        if ($seenPath.Add($path)) { $pool += $info; $shared[$path] = 1 }
                        else { $shared[$path]++ }
                    }
                }
            }
        }
    }
    $subSet = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($e in @($c.SubExts)) { [void]$subSet.Add([string]$e) }
    $imgSet = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($e in @($c.ImgExts)) { [void]$imgSet.Add([string]$e) }
    $results = New-Object 'System.Collections.Generic.List[object]'
    foreach ($info in $pool) {
        $ext = $info.Ext
        if (-not $ext) { $ext = $info.File.Extension.ToLower() }
        if (-not ($c.MoveAllSameName -or $subSet.Contains([string]$ext) -or $imgSet.Contains([string]$ext))) { continue }
        $score = 0.0
        $exact = $false
        $keys = $info.Keys
        if ($keys -contains $key) { $score = 1.0; $exact = $true }
        elseif ($c.MatchCompanions) {
            $keyScores = $info.KeyScores
            # Skip scoring only when the shared-word count proves the threshold is out of
            # reach: a key shares at most $sh video words and at most its own word count,
            # so its score is at most the bound below. No bound (no index, no cached
            # words, a missing entry) means no skip: the full scoring below decides.
            if ($shared -and $keyScores -and $vt.Count -gt 0) {
                $sh = -1
                if ($shared -is [long[]]) {
                    if ($null -ne $info.Idx) { $sh = $shared[[int]$info.Idx] }
                } else {
                    $candPath = $info.File.FullName
                    if ($shared.ContainsKey($candPath)) { $sh = [long]$shared[$candPath] }
                }
                if ($sh -ge 0) {
                    $possible = 0.0
                    $canBound = $true
                    $keyCounts = $info.KeyCounts
                    $nKeys = @($keys).Count
                    $nScores = @($keyScores).Count
                    $nCounts = 0
                    if ($null -ne $keyCounts) { $nCounts = @($keyCounts).Count }
                    for ($ki = 0; $ki -lt $nKeys; $ki++) {
                        if (-not $keys[$ki]) { continue }
                        if ($ki -ge $nScores) { $canBound = $false; break }
                        if ($null -ne $keyCounts) {
                            if ($ki -ge $nCounts) { $canBound = $false; break }
                            $kc = [int]$keyCounts[$ki]
                        } else { $kc = @($keyScores[$ki]).Count }
                        if ($kc -eq 0) { continue }
                        $m = [math]::Min($sh, [long]$kc)
                        $b = (($m / $vt.Count) + ($m / $kc)) / 2
                        if ($b -gt $possible) { $possible = $b }
                    }
                    if ($canBound -and $possible -lt $c.Threshold) { continue }
                }
            }
            for ($ki = 0; $ki -lt @($keys).Count; $ki++) {
                $k = $keys[$ki]
                if (-not $k) { continue }
                if ($keyScores -and $ki -lt @($keyScores).Count) { $kt = $keyScores[$ki] }
                else { $kt = @(Get-ScoreTokens $k) }
                $s = Get-MatchScore $vt $kt
                if ($s -gt $score) { $score = $s }
            }
            if ($score -lt $c.Threshold) { continue }
        }
        else { continue }
        $results.Add([pscustomobject]@{ File = $info.File; Score = $score; Exact = $exact })
    }
    return $results.ToArray()
}

# Files that belong to a video (the scored matches above, files only).
function Get-Companions($video, $othersInfo) {
    @(Get-CompanionMatches $video $othersInfo | ForEach-Object { $_.File })
}

# Gives each companion file to at most one video (plan 1.1): the highest name score wins;
# on a tie the file goes to nobody. An exact-name match beats a score match on a tie
# (plan 2.1 made the years drop out of the score, so both can be 1.0).
# $plan items carry .Extra, .ExtraScores and .ExtraExact (parallel arrays).
function Resolve-CompanionOverlaps($plan) {
    $best = @{}   # file path -> @{ Item; Score; Exact; Tie }
    foreach ($item in $plan) {
        if (-not $item.Extra -or $item.Extra.Count -eq 0) { continue }
        for ($i = 0; $i -lt $item.Extra.Count; $i++) {
            $path  = $item.Extra[$i].FullName
            $score = $item.ExtraScores[$i]
            $exact = $false
            if ($item.PSObject.Properties.Name -contains 'ExtraExact' -and $item.ExtraExact -and $i -lt @($item.ExtraExact).Count) { $exact = [bool]$item.ExtraExact[$i] }
            if (-not $best.ContainsKey($path)) {
                $best[$path] = @{ Item = $item; Score = $score; Exact = $exact; Tie = $false }
            } elseif ($score -gt $best[$path].Score) {
                $best[$path].Item = $item; $best[$path].Score = $score; $best[$path].Exact = $exact; $best[$path].Tie = $false
            } elseif ($score -eq $best[$path].Score) {
                if ($exact -and -not $best[$path].Exact) {
                    $best[$path].Item = $item; $best[$path].Exact = $true; $best[$path].Tie = $false
                } elseif ($best[$path].Exact -and -not $exact) {
                    $best[$path].Tie = $false
                } else {
                    $best[$path].Tie = $true
                }
            }
        }
    }
    foreach ($item in $plan) {
        if (-not $item.Extra -or $item.Extra.Count -eq 0) { continue }
        $keepFiles = @(); $keepScores = @(); $keepExact = @()
        for ($i = 0; $i -lt $item.Extra.Count; $i++) {
            $rec = $best[$item.Extra[$i].FullName]
            if (-not $rec.Tie -and [object]::ReferenceEquals($rec.Item, $item)) {
                $keepFiles += $item.Extra[$i]; $keepScores += $item.ExtraScores[$i]
                $e = $false
                if ($item.PSObject.Properties.Name -contains 'ExtraExact' -and $item.ExtraExact -and $i -lt @($item.ExtraExact).Count) { $e = [bool]$item.ExtraExact[$i] }
                $keepExact += $e
            }
        }
        $item.Extra = $keepFiles; $item.ExtraScores = $keepScores
        if ($item.PSObject.Properties.Name -contains 'ExtraExact') { $item.ExtraExact = $keepExact }
    }
}

# ================= Step A: scan a folder and build the plan =================
# Returns one object for the screen mode and for the window, so both behave the same.
# $OnProgress: scriptblock (done, total) called as the scan goes (plan 3.3).
# $CancelCheck: scriptblock that returns $true to stop the scan between videos (plan 3.3).
# Plan 4.3: $Config and $SelfPath come in as parameters, so a test can call the scan with
# its own values and no environment. A caller that gives none gets the program settings
# and the running file, so the old calls still work.
function Get-ScanResult([string]$scanPath, [string]$langMode, $OnProgress, $CancelCheck, $Config, [string]$SelfPath) {
    $cfg = $Config
    if (-not $cfg) { $cfg = $script:Config }
    $selfPath = $SelfPath
    if (-not $selfPath) { $selfPath = $env:BATFILE }
    $scanDir = $scanPath
    if ($scanDir -and $scanDir.Length -gt 3) { $scanDir = $scanDir.TrimEnd('\') }
    if ($scanDir) { $scanDir = [IO.Path]::GetFullPath($scanDir) }
    if (-not (Test-Path -LiteralPath $scanDir -PathType Container)) { throw "Folder not found: '$scanDir'" }

    $folders   = @(Get-ChildItem -LiteralPath $scanDir -Directory)
    $folderTok = @{}
    # Plan 3.1: an inverted word index. Each word points to the folders that carry it,
    # so a video only scores the folders that share at least one word with it.
    # A folder with no shared word scores 0, exactly as the full loop decided.
    $wordToFolders = @{}
    $folderTokSet = @{}
    foreach ($f in $folders) {
        $folderTokens = @(Get-ScoreTokens $f.Name)
        $folderTok[$f.FullName] = $folderTokens
        $set = New-Object 'System.Collections.Generic.HashSet[string]'
        foreach ($w in $folderTokens) { [void]$set.Add($w) }
        $folderTokSet[$f.FullName] = $set
        foreach ($w in $folderTokens) {
            if (-not $wordToFolders.ContainsKey($w)) { $wordToFolders[$w] = New-Object 'System.Collections.Generic.HashSet[string]' }
            [void]$wordToFolders[$w].Add($f.FullName)
        }
    }

    $allVideos = @(Get-ChildItem -LiteralPath $scanDir -File | Where-Object { $cfg.Exts -contains $_.Extension.ToLower() })
    $videos    = @($allVideos | Where-Object { Test-Lang $_.BaseName $langMode })
    $others    = @(Get-ChildItem -LiteralPath $scanDir -File | Where-Object { $cfg.Exts -notcontains $_.Extension.ToLower() -and $_.FullName -ne $selfPath })

    # Plan 3.1: each other file gets its Keys and its score words once, here at the start.
    # Get-CompanionMatches then reuses them instead of recomputing them for every video.
    $othersInfo = @()
    $oi = 0
    foreach ($o in $others) {
        $keys = @(Get-Stems $o.Name | ForEach-Object { Get-Key $_ } | Where-Object { $_ })
        # Keep each key's score words as its own array. A plain @(...) here flattens them
        # into single words, so Get-CompanionMatches would score word against word.
        $keyScores = New-Object 'System.Collections.Generic.List[object]'
        foreach ($k in $keys) { $keyScores.Add([object[]]@(Get-ScoreTokens $k)) }
        $keyScoresArr = $keyScores.ToArray()
        $othersInfo += [pscustomobject]@{
            File      = $o
            Keys      = $keys
            KeyScores = $keyScoresArr
            KeyCounts = @($keyScoresArr | ForEach-Object { @($_).Count })
            Idx       = $oi
            Ext       = $o.Extension.ToLower()
        }
        $oi++
    }
    $skipped = $allVideos.Count - $videos.Count

    # Plan 3.1: one inverted companion index, built once. Each score word points to the
    # positions (Idx) of the other files that carry it, so a video only scores its own
    # candidates and gathering them stays cheap even when every name shares words.
    # Every word is indexed, common ones too, and there is no separate exact-key index:
    # a file with the same key as the video shares its words, so the word index finds it.
    # Skipping common words would lose valid matches (review note 2).
    $compByWord = @{}
    foreach ($info in $othersInfo) {
        $words = New-Object 'System.Collections.Generic.HashSet[string]'
        foreach ($ks in $info.KeyScores) { foreach ($w in $ks) { [void]$words.Add($w) } }
        foreach ($w in $words) {
            if (-not $compByWord.ContainsKey($w)) { $compByWord[$w] = New-Object 'System.Collections.Generic.List[int]' }
            $compByWord[$w].Add([int]$info.Idx)
        }
    }
    $script:CompanionIndex = [pscustomobject]@{ ByWord = $compByWord; Entries = $othersInfo }

    $plan = @(); $noMatch = @()
    $newFolders = @{}   # name (lower case) -> the folder object that the move will create
    $vi = 0
    foreach ($v in $videos) {
        $vi++
        if ($CancelCheck -and (& $CancelCheck)) { throw 'Scan cancelled.' }
        if ($OnProgress) { & $OnProgress $vi $videos.Count }
        $videoTokens = @(Get-ScoreTokens $v.BaseName)
        $best = $null; $bestScore = 0; $bestLen = 0; $tieFolders = @()
        $candidates = New-Object 'System.Collections.Generic.HashSet[string]'
        foreach ($w in $videoTokens) {
            if ($wordToFolders.ContainsKey($w)) {
                foreach ($fp in $wordToFolders[$w]) { [void]$candidates.Add($fp) }
            }
        }
        foreach ($f in $folders) {
            if (-not $candidates.Contains($f.FullName)) { continue }
            $folderTokens = $folderTok[$f.FullName]
            $score = Get-MatchScore $videoTokens $folderTokSet[$f.FullName]
            if ($score -eq 0) { continue }
            # On a score tie, prefer the more specific folder (more words in its name)
            if (-not $best -or $score -gt $bestScore -or ($score -eq $bestScore -and $folderTokens.Count -gt $bestLen)) {
                $bestScore = $score; $best = $f; $bestLen = $folderTokens.Count; $tieFolders = @($f)
            }
            elseif ($score -eq $bestScore -and $folderTokens.Count -eq $bestLen) {
                # An exact tie (same score and same word count) is kept, not decided silently (plan 2.2)
                if ($tieFolders -notcontains $f) { $tieFolders += $f }
            }
        }
        $isTie = ($tieFolders.Count -gt 1 -and $bestScore -ge $cfg.Threshold)
        if ($isTie) {
            $cm = @(Get-CompanionMatches $v $othersInfo)
            $plan += [pscustomobject]@{ Video = $v; Folder = $tieFolders[0]; Score = [math]::Round($bestScore * 100); Extra = @($cm | ForEach-Object { $_.File }); ExtraScores = @($cm | ForEach-Object { $_.Score }); ExtraExact = @($cm | ForEach-Object { [bool]$_.Exact }); IsSub = $false; IsNew = $false; Tie = $true; TieFolders = @($tieFolders) }
        }
        elseif ($best -and $bestScore -ge $cfg.Threshold) {
            $cm = @(Get-CompanionMatches $v $othersInfo)
            $plan += [pscustomobject]@{ Video = $v; Folder = $best; Score = [math]::Round($bestScore * 100); Extra = @($cm | ForEach-Object { $_.File }); ExtraScores = @($cm | ForEach-Object { $_.Score }); ExtraExact = @($cm | ForEach-Object { [bool]$_.Exact }); IsSub = $false; IsNew = $false; Tie = $false; TieFolders = @() }
        }
        elseif ($cfg.CreateFolder) {
            # No folder matches: the video gets its own folder, made at move time
            $name = Get-FolderName $v.Name
            $key  = $name.ToLower()
            $target = $null
            if ($newFolders.ContainsKey($key)) { $target = $newFolders[$key] }
            if (-not $target) {
                $same = @($folders | Where-Object { $_.Name -eq $name })
                if ($same.Count -gt 0) { $target = $same[0] }
                else { $target = [pscustomobject]@{ Name = $name; FullName = (Join-Path $scanDir $name); IsNew = $true } }
                $newFolders[$key] = $target
            }
            $cm = @(Get-CompanionMatches $v $othersInfo)
            $plan += [pscustomobject]@{ Video = $v; Folder = $target; Score = 0; Extra = @($cm | ForEach-Object { $_.File }); ExtraScores = @($cm | ForEach-Object { $_.Score }); ExtraExact = @($cm | ForEach-Object { [bool]$_.Exact }); IsSub = $false; IsNew = [bool]$target.IsNew; Tie = $false; TieFolders = @() }
        }
        else {
            $noMatch += $v.Name
        }
    }
    if ($OnProgress) { & $OnProgress $videos.Count $videos.Count }

    # ---- Subtitles left behind in the main folder without their video (e.g. the video was moved in an earlier run) ----
    # A companion file belongs to at most one video: a tie goes to nobody (plan 1.1).
    Resolve-CompanionOverlaps $plan

    $moving = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($item in $plan) { foreach ($e in $item.Extra) { [void]$moving.Add($e.FullName) } }

    # Plan 2.3: every subtitle extension follows the same orphan rule (.txt/.xml/.json3 included).
    $orphanExts = @($cfg.SubExts)
    $orphans = @($others | Where-Object { $orphanExts -contains $_.Extension.ToLower() -and -not $moving.Contains($_.FullName) })
    $folderIndexKeys = 0
    if ($orphans.Count -gt 0) {
        # Plan 3.2: one pass over every subfolder builds the index key -> folder once.
        # Every orphan subtitle reuses it. The first folder that holds a video wins.
        $inFolders = @{}
        foreach ($f in $folders) {
            if ($CancelCheck -and (& $CancelCheck)) { throw 'Scan cancelled.' }
            Get-ChildItem -LiteralPath $f.FullName -File -Recurse -ErrorAction SilentlyContinue |
                Where-Object { $cfg.Exts -contains $_.Extension.ToLower() } |
                ForEach-Object { $k = Get-Key $_.BaseName; if ($k -and -not $inFolders.ContainsKey($k)) { $inFolders[$k] = $_.Directory } }
        }
        foreach ($v in $allVideos) {
            $k = Get-Key $v.BaseName
            if ($k -and -not $inFolders.ContainsKey($k)) { $inFolders[$k] = $v.Directory }
        }
        $folderIndexKeys = $inFolders.Count
        foreach ($o in $orphans) {
            if ($CancelCheck -and (& $CancelCheck)) { throw 'Scan cancelled.' }
            if (-not (Test-Lang ([IO.Path]::GetFileNameWithoutExtension($o.Name)) $langMode)) { continue }
            $dest = $null
            foreach ($stem in (Get-Stems $o.Name)) {
                $k = Get-Key $stem
                if ($k -and $inFolders.ContainsKey($k)) { $dest = $inFolders[$k]; break }
            }
            # No video anywhere: leave the subtitle alone. A subtitle never moves without its video.
            if (-not $dest) { continue }
            # The video is still in the main folder: leave the subtitle beside it.
            if ($dest.FullName.TrimEnd('\') -eq $scanDir.TrimEnd('\')) { continue }
            $plan += [pscustomobject]@{ Video = $o; Folder = $dest; Score = 100; Extra = @(); ExtraScores = @(); ExtraExact = @(); IsSub = $true; IsNew = $false; Tie = $false; TieFolders = @() }
            [void]$moving.Add($o.FullName)
        }
    }

    # Plan 2.4: no file may appear twice in the whole plan. A duplicate is dropped and
    # counted in Skipped, with the reason kept in SkippedReasons for the screen.
    $skippedReasons = @()
    $seenPaths = New-Object 'System.Collections.Generic.HashSet[string]'
    $cleanPlan = @()
    foreach ($item in $plan) {
        if (-not $seenPaths.Add($item.Video.FullName)) {
            $skipped++
            $skippedReasons += "$($item.Video.Name): already in the plan (duplicate)"
            continue
        }
        $cleanExtras = @(); $cleanScores = @(); $cleanExact = @()
        for ($i = 0; $i -lt @($item.Extra).Count; $i++) {
            $e = $item.Extra[$i]
            if ($seenPaths.Add($e.FullName)) {
                $cleanExtras += $e
                $cleanScores += $item.ExtraScores[$i]
                $cleanExact  += $item.ExtraExact[$i]
            } else {
                $skipped++
                $skippedReasons += "$($e.Name): already in the plan (duplicate)"
            }
        }
        $item.Extra = $cleanExtras; $item.ExtraScores = $cleanScores; $item.ExtraExact = $cleanExact
        $cleanPlan += $item
    }
    $plan = $cleanPlan

    # Subtitle report (shown on screen)
    $subFiles     = @($others | Where-Object { $cfg.SubExts -contains $_.Extension.ToLower() })
    $subUnmatched = @($subFiles | Where-Object { -not $moving.Contains($_.FullName) })
    $subWillMove  = $subFiles.Count - $subUnmatched.Count

    $modeName = @{ A = 'All languages'; R = 'Arabic only'; E = 'Non-Arabic only' }[$langMode]
    [pscustomobject]@{
        Path         = $scanDir
        Mode         = $langMode
        ModeName     = $modeName
        Plan         = @($plan)
        NoMatch      = @($noMatch)
        Videos       = $videos.Count
        Skipped      = $skipped
        SkippedReasons = @($skippedReasons)
        Folders      = $folders.Count
        SubFiles     = $subFiles.Count
        SubUnmatched = @($subUnmatched)
        SubWillMove  = $subWillMove
        FolderIndexKeys = $folderIndexKeys
    }
    $script:CompanionIndex = $null
}

# ================= Step B: move (works with long paths, over 260 characters) =================
# Adds the \\?\ prefix so Windows skips the 260-character limit
function Get-LongPath([string]$path) {
    if ($path.StartsWith('\\?\')) { return $path }
    if ($path.StartsWith('\\'))   { return '\\?\UNC\' + $path.Substring(2) }   # network path
    return '\\?\' + $path
}

# Moves a file with the Windows API directly (MoveFileEx), so .NET's path checks can't reject
# names with unusual characters (Cyrillic, long names, etc.) and the 260-character limit doesn't apply
if (-not ('Win32.Native' -as [type])) {
    Add-Type -Namespace Win32 -Name Native -MemberDefinition @'
[DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
public static extern bool MoveFileExW(string lpExistingFileName, string lpNewFileName, uint dwFlags);
[DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
public static extern uint GetFileAttributesW(string lpFileName);
[DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
public static extern bool CreateDirectoryW(string lpPathName, IntPtr lpSecurityAttributes);
[DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
[return: MarshalAs(UnmanagedType.Bool)]
public static extern bool DeleteFileW(string lpFileName);
'@ 
}

# Makes the folder with the Windows API too, so the .NET path checks can not reject the name.
# Returns $true when this call made the folder, $false when it was already there.
function New-FolderLong($folder) {
    $lp = Get-LongPath $folder.FullName
    if ([Win32.Native]::CreateDirectoryW($lp, [IntPtr]::Zero)) { return $true }
    $code = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
    if ($code -eq 183) { return $false }                                                   # already exists
    if ([Win32.Native]::GetFileAttributesW($lp) -ne [uint32]::MaxValue) { return $false }  # already exists
    throw ((New-Object ComponentModel.Win32Exception $code).Message + " (code $code)")
}

function Move-Long($file, $folder, [long]$srcSize = -1) {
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
    # plan 1.6: the file must really be at the destination
    if ([Win32.Native]::GetFileAttributesW($ldst) -eq [uint32]::MaxValue) {
        throw "Move reported success but the file is not at the destination: '$dst'"
    }
    # plan 1.5: a cross-drive move copies, then deletes. A cut copy is a bad file:
    # never keep it as if it were good. Size must match the source size read before the move.
    if ($srcSize -ge 0) {
        $dstSize = -1
        try { $dstSize = (New-Object IO.FileInfo $dst).Length } catch { $dstSize = -1 }
        if ($dstSize -ne $srcSize) {
            try { [void][Win32.Native]::DeleteFileW($ldst) } catch {}
            throw "Incomplete copy (size $dstSize <> $srcSize): '$dst'"
        }
    }
}

# ---- undo log: one line per moved or failed file ----
# The log goes inside the folder that the run made. When the run makes no new folder, the log
# goes in the scanned folder beside the videos. Each line is written at once (plan 1.2),
# so a crash mid-run still leaves a usable log for the files already done.
# The file is created lazily: at the first new folder, else at the first line, else at the end.
# Plan 4.2: the log is one object per move, not script state. Start-Log returns the object,
# and Write-Log and Save-Log take it as a parameter. Two moves in one session never mix.
function New-LogObject([string]$fallbackFolder) {
    [pscustomobject]@{
        Path           = ''
        Lines          = 0
        Writer         = $null
        FallbackFolder = $fallbackFolder
        Started        = $true
    }
}

# Opens the log file. Tries the preferred folder (first new folder) then the fallback
# (scanned folder); the plain path first, then the long-path form (works inside the .exe).
function Open-Log($log, [string]$folder) {
    if (-not $log) { return $false }
    $base = 'move_log_' + (Get-Date -Format 'yyyyMMdd_HHmmss') + '_' + $PID
    $utf8 = New-Object Text.UTF8Encoding($false)
    # Two moves can start in the same second. Add a counter until the name is free.
    for ($n = 1; $n -le 999; $n++) {
        $name = $base + '.txt'
        if ($n -gt 1) { $name = $base + '_' + $n + '.txt' }
        foreach ($path in @((Join-Path $folder $name), (Get-LongPath (Join-Path $folder $name)))) {
            $fs = $null
            try {
                $fs = [IO.FileStream]::new($path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::ReadWrite)
                $log.Writer = [IO.StreamWriter]::new($fs, $utf8)
                $log.Path = Join-Path $folder $name
                $log.Writer.WriteLine('Move log - ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
                $log.Writer.Flush()
                $log.Lines++
                return $true
            } catch {
                # A StreamWriter that fails leaves the file handle open. Close it here.
                if ($log.Writer) {
                    try { $log.Writer.Dispose() } catch {}
                    $log.Writer = $null
                } elseif ($fs) {
                    try { $fs.Dispose() } catch {}
                }
            }
        }
        if (Test-Path -LiteralPath (Join-Path $folder $name)) { continue }
        break
    }
    return $false
}

function Start-Log([string]$fallbackFolder) {
    return (New-LogObject $fallbackFolder)
}

function Write-Log($log, [string]$line) {
    if (-not $log -or -not $log.Started) { return }
    if (-not $log.Writer) {
        if (-not (Open-Log $log $log.FallbackFolder)) { return }
    }
    try {
        $log.Writer.WriteLine($line)
        $log.Writer.Flush()
        $log.Lines++
    } catch {}
}

# The log prefers the new folder of this run. When the first write already chose the
# fallback folder, this is a no-op (the log is one file, lines are never split).
function Move-LogToFolder($log, [string]$folder) {
    if (-not $log -or $log.Writer) { return }
    [void](Open-Log $log $folder)
}

# Flushes and closes the writer, and returns the log path (empty when nothing was written).
function Save-Log($log) {
    $filePath = ''
    if ($log) {
        if ($log.Writer) {
            try { $log.Writer.Flush() } catch {}
            try { $log.Writer.Dispose() } catch {}
        }
        $log.Writer = $null
        $log.Started = $false
        if ($log.Path) { $filePath = $log.Path }
    }
    return $filePath
}

function Close-Log($log) {
    [void](Save-Log $log)
}

# Plan 4.5: every error has the same three fields (File, Message, Code), so the UI can
# print any of them the same way. The core never prints; the window and the text mode do.
# Code: EXISTS, INCOMPLETE, MISSING, DENIED, MOVE, or the empty string for an unknown kind.
function New-MoveError([string]$file, [string]$message, [string]$code, [bool]$isExtra = $false, [int]$extraCount = 0) {
    [pscustomobject]@{
        File       = $file
        Message    = $message
        Code       = $code
        IsExtra    = $isExtra
        ExtraCount = $extraCount
    }
}

# A short code for a failure message, so a caller can test the kind without reading the text.
function Get-MoveErrorCode([string]$message) {
    if ($message -match 'already exists') { return 'EXISTS' }
    if ($message -match 'Incomplete copy') { return 'INCOMPLETE' }
    if ($message -match 'not at the destination') { return 'MISSING' }
    if ($message -match 'denied|Access') { return 'DENIED' }
    return 'MOVE'
}

# Moves every item of the plan. Returns the counts, the structured errors, and the log path.
# Errors are returned as objects; the UI prints them (plan 1.4).
# -DryRun (plan 3.7): count and log only. No file and no folder is touched on disk.
# $CancelCheck (plan 3.3): scriptblock that returns $true to stop between plan items.
# $OnProgress (plan 3.3 fix): scriptblock (done, total) called as the move goes.
function Invoke-Move($movePlan, [string]$movePath, [switch]$DryRun, $CancelCheck, $OnProgress) {
    $ok = 0; $fail = 0; $extraOk = 0; $extraFail = 0
    $cancelled = $false
    $errors = New-Object System.Collections.Generic.List[object]
    $madeFolders = New-Object 'System.Collections.Generic.HashSet[string]'
    $newHome = $null   # the first new folder: the log goes inside it
    $log = $null
    if (@($movePlan).Count -gt 0) { $log = Start-Log $movePath }
    $planList = @($movePlan)
    foreach ($idx in 0..($planList.Count - 1)) {
        if ($CancelCheck -and (& $CancelCheck)) {
            $cancelled = $true
            Write-Log $log 'CANCELLED - the move stopped before this item'
            break
        }
        $item = $planList[$idx]
        if ($OnProgress) { & $OnProgress ($idx + 1) $planList.Count }
        if ($DryRun) {
            $dryExtra = @($item.Extra).Count
            Write-Log $log ("DRY     " + $item.Video.FullName + "  ->  " + $item.Folder.FullName)
            if ($item.IsNew) { Write-Log $log ("DRY     new folder " + $item.Folder.FullName) }
            foreach ($e in $item.Extra) { Write-Log $log ("DRY     " + $e.FullName + "  ->  " + $item.Folder.FullName) }
            if ($item.IsSub) { $extraOk += 1 + $dryExtra } else { $ok++; $extraOk += $dryExtra }
            continue
        }
        try {
            # a folder that the scan proposed does not exist yet
            if ($item.Folder.IsNew -and $madeFolders.Add($item.Folder.FullName)) {
                if (New-FolderLong $item.Folder) {
                    if (-not $newHome) {
                        $newHome = $item.Folder.FullName
                        # open the log inside the new folder before the first line
                        Move-LogToFolder $log $newHome
                    }
                    Write-Log $log ("MADE   " + $item.Folder.FullName)
                }
            }
            $srcSize = -1
            try { $srcSize = $item.Video.Length } catch { $srcSize = -1 }
            Move-Long $item.Video $item.Folder $srcSize
            Write-Log $log ("MOVED  " + $item.Video.FullName + "  ->  " + $item.Folder.FullName)
            if ($item.IsSub) { $extraOk++ } else { $ok++ }
        } catch {
            if ($item.IsSub) { $extraFail++ } else { $fail++ }
            $msg = $_.Exception.Message
            if ($_.Exception.InnerException) { $msg = $_.Exception.InnerException.Message }
            $errors.Add((New-MoveError $item.Video.Name $msg (Get-MoveErrorCode $msg) $false @($item.Extra).Count))
            Write-Log $log ("FAILED " + $item.Video.FullName + "  ->  " + $item.Folder.FullName + "  :  " + $msg)
            continue   # video not moved, so keep its subtitles beside it
        }
        foreach ($e in $item.Extra) {
            try {
                $srcSize = -1
                try { $srcSize = $e.Length } catch { $srcSize = -1 }
                Move-Long $e $item.Folder $srcSize
                Write-Log $log ("MOVED  " + $e.FullName + "  ->  " + $item.Folder.FullName)
                $extraOk++
            }
            catch {
                $extraFail++
                $msg = $_.Exception.Message
                if ($_.Exception.InnerException) { $msg = $_.Exception.InnerException.Message }
                $errors.Add((New-MoveError $e.Name $msg (Get-MoveErrorCode $msg) $true 0))
                Write-Log $log ("FAILED " + $e.FullName + "  ->  " + $item.Folder.FullName + "  :  " + $msg)
            }
        }
    }
    $logPath = Save-Log $log
    # If the log never opened (no writes), LogPath stays empty on purpose.
    [pscustomobject]@{ Ok = $ok; Fail = $fail; ExtraOk = $extraOk; ExtraFail = $extraFail; Errors = $errors; LogPath = $logPath; Cancelled = $cancelled }
}

# ================= Settings file (plan 3.4, 3.5) =================
# settings.json sits beside the program. Save writes the current Config values
# plus the last folder. Load reads the file when it exists and ignores it when
# it does not, when it is bad JSON, or when a value is out of range (plan 3.4).
# Reset deletes the file; the next start then uses the defaults again.

function Get-SettingsPath {
    $dir = $env:BATDIR
    if (-not $dir) { try { $dir = [AppDomain]::CurrentDomain.BaseDirectory } catch { $dir = $PWD.Path } }
    return (Join-Path $dir 'settings.json')
}

function Save-Settings([string]$filePath) {
    if (-not $filePath) { $filePath = Get-SettingsPath }
    $c = $script:Config
    $data = [pscustomobject]@{
        Threshold            = [double]$c.Threshold
        Exts                 = @($c.Exts)
        ImgExts              = @($c.ImgExts)
        MoveAllSameName      = [bool]$c.MoveAllSameName
        CreateFolder         = [bool]$c.CreateFolder
        MatchCompanions      = [bool]$c.MatchCompanions
        IgnoreQualityTokens  = [bool]$c.IgnoreQualityTokens
        LastFolder           = [string]$c.LastFolder
    }
    $json = $data | ConvertTo-Json -Depth 3
    $utf8 = New-Object Text.UTF8Encoding($false)
    try {
        [IO.File]::WriteAllText($filePath, $json, $utf8)
    } catch {
        try { [IO.File]::WriteAllText((Get-LongPath $filePath), $json, $utf8) } catch { throw }
    }
}

# Reads the file into $script:Config. Any problem (no file, bad JSON, bad value)
# restores the defaults (threshold 0.75 and the default rules), so a shared or
# broken file can not break the run and can not leave half-applied values (plan 3.4).
function Reset-ConfigToDefaults {
    $c = $script:Config
    if (-not $c) { return }
    $c.Threshold = 0.75
    $c.Exts = @('.mp4', '.mkv', '.avi', '.mov', '.wmv', '.flv', '.webm', '.m4v')
    $c.ImgExts = @('.jpg', '.jpeg', '.png', '.webp', '.bmp', '.gif', '.tif', '.tiff')
    $c.MoveAllSameName = $false
    $c.CreateFolder = $true
    $c.MatchCompanions = $true
    $c.IgnoreQualityTokens = $true
}

function Load-Settings([string]$filePath) {
    if (-not $filePath) { $filePath = Get-SettingsPath }
    if (-not (Test-Path -LiteralPath $filePath -PathType Leaf)) { return }
    $text = $null
    try { $text = [IO.File]::ReadAllText($filePath) } catch { Reset-ConfigToDefaults; return }
    $data = $null
    try { $data = $text | ConvertFrom-Json } catch { Reset-ConfigToDefaults; return }
    if (-not $data) { Reset-ConfigToDefaults; return }
    $c = $script:Config
    if ($data.PSObject.Properties.Name -contains 'Threshold') {
        $t = 0.0
        if ([double]::TryParse([string]$data.Threshold, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$t) -and $t -ge 0.01 -and $t -le 1.0) {
            $c.Threshold = $t
        } else { $c.Threshold = 0.75 }
    }
    foreach ($name in @('Exts', 'ImgExts')) {
        if ($data.PSObject.Properties.Name -contains $name) {
            $list = @()
            foreach ($e in @($data.$name)) {
                $v = ([string]$e).Trim().ToLower()
                if ($v -match '^\.?[a-z0-9]+$') {
                    if (-not $v.StartsWith('.')) { $v = '.' + $v }
                    $list += $v
                }
            }
            if ($list.Count -gt 0) { $c.$name = $list }
        }
    }
    foreach ($name in @('MoveAllSameName', 'CreateFolder', 'MatchCompanions', 'IgnoreQualityTokens')) {
        if ($data.PSObject.Properties.Name -contains $name) {
            $b = $false
            if ([bool]::TryParse([string]$data.$name, [ref]$b)) { $c.$name = $b }
        }
    }
    if ($data.PSObject.Properties.Name -contains 'LastFolder') {
        $lf = [string]$data.LastFolder
        if ($lf) {
            if ($c.PSObject.Properties.Name -contains 'LastFolder') { $c.LastFolder = $lf }
            else { $c | Add-Member -NotePropertyName LastFolder -NotePropertyValue $lf }
        }
    }
}

# The last folder, from the settings data (empty string when none was saved).
function Get-LastFolder {
    $c = $script:Config
    if (-not $c) { return '' }
    if ($c.PSObject.Properties.Name -contains 'LastFolder') { return [string]$c.LastFolder }
    return ''
}

function Set-LastFolder([string]$folder) {
    $c = $script:Config
    if (-not $folder) { return }
    if ($c.PSObject.Properties.Name -contains 'LastFolder') { $c.LastFolder = $folder }
    else { $c | Add-Member -NotePropertyName LastFolder -NotePropertyValue $folder }
}

# "Reset to defaults" in the window buttons: delete the file. The values in
# memory stay until the next start, where the defaults apply again.
function Remove-SettingsFile([string]$filePath) {
    if (-not $filePath) { $filePath = Get-SettingsPath }
    try { Remove-Item -LiteralPath $filePath -Force -ErrorAction Stop } catch {}
    try { if (Test-Path -LiteralPath $filePath) { [IO.File]::Delete((Get-LongPath $filePath)) } } catch {}
}

# ================= Background scan and move (plan 3.3) =================
# The scan and the move run in a new runspace on a thread-pool thread, so the window
# never stops answering. Progress comes back through an object that both threads can
# see (a Synchronized hashtable). Cancel sets a flag the worker reads between files,
# so a file that is already moving finishes first, and the rest stays put.
# The worker script is built from the live function texts, so this file always runs
# the same code as the foreground path, with no second copy to keep in step.

# A token the UI thread sets and the worker thread reads.
function New-CancelToken {
    $t = [hashtable]::Synchronized(@{ Requested = $false; Done = 0; Total = 0; IsFinished = $false; Error = $null })
    return $t
}

function Request-Cancel($token) {
    if ($token) { $token.Requested = $true }
}

function Test-CancelRequested($token) {
    if (-not $token) { return $false }
    return [bool]$token.Requested
}

# The function texts the worker needs, in load order. The window uses the same list
# when it built inlines the core files, so the worker behaves like the foreground.
$script:CoreFunctionNames = @(
    'Normalize-Text', 'Get-Tokens', 'Get-ScoreTokens', 'Get-Key', 'Get-FolderName', 'Get-Stems',
    'Get-MatchScore', 'Test-Lang', 'Get-CompanionMatches', 'Get-Companions', 'Resolve-CompanionOverlaps',
    'Get-ScanResult',
    'Get-LongPath', 'New-FolderLong', 'Move-Long', 'New-LogObject', 'Open-Log', 'Start-Log', 'Write-Log', 'Move-LogToFolder', 'Save-Log', 'Close-Log',
    'New-MoveError', 'Get-MoveErrorCode', 'Invoke-Move',
    'Get-SettingsPath', 'Save-Settings', 'Reset-ConfigToDefaults', 'Load-Settings', 'Get-LastFolder', 'Set-LastFolder', 'Remove-SettingsFile'
)

function Get-FunctionDefText([string]$name) {
    $cmd = Get-Command $name -ErrorAction SilentlyContinue
    if (-not $cmd) { return $null }
    $sb = $cmd.ScriptBlock
    $text = $sb.ToString()
    # Put the params inside the function header: function Name(params) { body }
    # The scriptblock text opens with the param block, so the header takes the params
    # from the first '(' to its matching ')' and the rest is the body.
    $open = $text.IndexOf('(')
    if ($open -lt 0 -or $text -notmatch '^\s*param\s*\(') {
        return ('function ' + $name + ' { ' + $text + ' }')
    }
    $depth = 0; $close = -1
    for ($i = $open; $i -lt $text.Length; $i++) {
        if ($text[$i] -eq '(') { $depth++ }
        elseif ($text[$i] -eq ')') { $depth--; if ($depth -eq 0) { $close = $i; break } }
    }
    if ($close -lt 0) { return ('function ' + $name + ' ' + $text) }
    $params = $text.Substring($open, $close - $open + 1)
    $rest = $text.Substring($close + 1).TrimStart()
    # Strip a leading param block already present, then wrap the rest as the body.
    if ($rest.StartsWith('param')) {
        $o2 = $rest.IndexOf('('); $d2 = 0; $c2 = -1
        for ($j = $o2; $j -lt $rest.Length; $j++) {
            if ($rest[$j] -eq '(') { $d2++ }
            elseif ($rest[$j] -eq ')') { $d2--; if ($d2 -eq 0) { $c2 = $j; break } }
        }
        if ($c2 -ge 0) { $rest = $rest.Substring($c2 + 1).TrimStart() }
    }
    return ('function ' + $name + $params + ' { ' + $rest + ' }')
}

# The whole worker preamble: the live Config object plus every function text.
# $script:Config is copied into the runspace session state before the script runs.
function Get-WorkerScriptText {
    $parts = [System.Collections.Generic.List[string]]::new()
    [void]$parts.Add('$ErrorActionPreference = ''Stop''')
    [void]$parts.Add('$script:Config = $inputConfig')
    [void]$parts.Add('$env:BATDIR = $inputBatDir')
    [void]$parts.Add('$env:BATFILE = $inputBatFile')
    foreach ($n in $script:CoreFunctionNames) {
        $def = Get-FunctionDefText $n
        if ($def) { [void]$parts.Add($def) }
    }
    return ($parts -join "`n")
}

# The work body the window runs for a scan. It reads the inputs from session
# variables set by Start-BackgroundWork, so no param block is needed.
$script:ScanWorkBody = @'
$script:Config = $inputConfig
$env:BATDIR = $inputBatDir
$env:BATFILE = $inputBatFile
$tok = $inputToken
$onProg = { param($done, $total) $tok.Done = $done; $tok.Total = $total }
$cancelCheck = { [bool]$tok.Requested }
Get-ScanResult $inputPath $inputMode $onProg $cancelCheck
'@

# The work body for a move (real or dry). $inputPlan carries the chosen items.
$script:MoveWorkBody = @'
$script:Config = $inputConfig
$env:BATDIR = $inputBatDir
$env:BATFILE = $inputBatFile
$tok = $inputToken
$onProg = { param($done, $total) $tok.Done = $done; $tok.Total = $total }
$cancelCheck = { [bool]$tok.Requested }
if ($inputDryRun) {
    Invoke-Move $inputPlan $inputPath -DryRun $cancelCheck $onProg
} else {
    Invoke-Move $inputPlan $inputPath -DryRun:$false $cancelCheck $onProg
}
'@

# Starts work on a thread-pool thread. Returns a handle:
# @{ Token; PowerShell; Runspace; Async; Job }
# $workScript is the body that calls the core functions, with $inputConfig, $inputToken,
# $inputPlan, $inputPath, $inputMode, $inputDryRun in scope when it runs.
function Start-BackgroundWork([string]$workScript, $planValue, [string]$pathValue, [string]$modeValue, [bool]$dryRunValue) {
    $token = New-CancelToken
    $rs = [runspacefactory]::CreateRunspace([runspacefactory]::CreateRunspace().RunspaceConfiguration)
    try { $rs.Open() } catch { $rs.Close(); throw }
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    $preamble = Get-WorkerScriptText
    $batDir = $env:BATDIR
    $batFile = $env:BATFILE
    $ps.Runspace.SessionStateProxy.SetVariable('inputConfig', $script:Config)
    $ps.Runspace.SessionStateProxy.SetVariable('inputToken', $token)
    $ps.Runspace.SessionStateProxy.SetVariable('inputPlan', $planValue)
    $ps.Runspace.SessionStateProxy.SetVariable('inputPath', $pathValue)
    $ps.Runspace.SessionStateProxy.SetVariable('inputMode', $modeValue)
    $ps.Runspace.SessionStateProxy.SetVariable('inputDryRun', $dryRunValue)
    $ps.Runspace.SessionStateProxy.SetVariable('inputBatDir', $batDir)
    $ps.Runspace.SessionStateProxy.SetVariable('inputBatFile', $batFile)
    $ps.Runspace.SessionStateProxy.SetVariable('token', $token)
    [void]$ps.AddScript($preamble + "`n" + $workScript)
    $async = $ps.BeginInvoke()
    return [pscustomobject]@{ Token = $token; PowerShell = $ps; Runspace = $rs; Async = $async }
}

# Polls one handle. -Wait blocks. Returns @{ Finished; Error; Output }.
function Get-BackgroundResult($handle, [switch]$Wait) {
    if (-not $handle) { return [pscustomobject]@{ Finished = $true; Error = $null; Output = $null } }
    if ($Wait) { while (-not $handle.Async.IsCompleted) { Start-Sleep -Milliseconds 10 } }
    if (-not $handle.Async.IsCompleted) {
        return [pscustomobject]@{ Finished = $false; Error = $null; Output = $null }
    }
    $output = $null; $err = $null
    try { $output = @($handle.PowerShell.EndInvoke($handle.Async)) } catch { $err = $_.Exception.Message }
    if ($handle.PowerShell.Streams.Error.Count -gt 0 -and -not $err) {
        $err = ($handle.PowerShell.Streams.Error | ForEach-Object { $_.Exception.Message }) -join '; '
    }
    return [pscustomobject]@{ Finished = $true; Error = $err; Output = $output }
}

function Stop-BackgroundWork($handle) {
    if (-not $handle) { return }
    try { if (-not $handle.Async.IsCompleted) { $handle.PowerShell.Stop() } } catch {}
    try { $handle.PowerShell.Dispose() } catch {}
    try { $handle.Runspace.Close() } catch {}
    try { $handle.Runspace.Dispose() } catch {}
}

# ================= Texts: the long messages of the window in one place =================

# The "How it works" page. It tells the same steps for the window and the text mode.
function Get-HowItWorksText {
@'
How the program works

1. Find the folder
The program reads the folder that holds the script or the .exe. The .bat file
passes its own folder. The program never moves itself.

2. Choose which names to read
A = all names, R = names with Arabic letters, E = names without Arabic letters.

3. Read the folder
It lists the subfolders and the video files in the main folder. A video is a file
with one of the video extensions set on the Settings page.

4. Score each video against each subfolder
The name is split into words. Arabic letter variants are unified and diacritics are
removed. Quality words (1080p, x264, ...) and years (2024) do not count in the score,
so The.Movie.2024.1080p.x264.mp4 scores like The Movie. The score has two halves: the
part of the video words found in the folder, and the part of the folder words found in
the video. The average is the score. The best folder wins. On a score tie, the folder
with more words wins. On an exact tie (same score and same word count) the program
asks you to pick one of the folders; nothing moves silently. A folder below the
minimum score is not used. If no folder reaches the minimum, the video gets a new
folder named after it. This is the "Make a folder" value on the Settings page.

5. Attach the files that belong to the video
Subtitles and pictures move with the video. A file belongs to the video in two ways:
  a) its name equals the video name, with up to two language tags allowed:
     Video.mp4 + Video.en.srt + Video.ar.forced.srt
  b) its words reach the minimum score of the video name, so tags do not stop it:
     [Arabic] Video [site.com].srt and Video.jpg move with Video.mp4
Rule (b) is the "Match by name score" value. Other files stay. The "Move every file"
value takes every file with the same name.

6. Handle subtitles left in the main folder
A subtitle with no video in the main folder is matched to a video that was moved
before. It moves only when that video sits in a subfolder. A subtitle never moves
while its video is still in the main folder.

7. Show the plan
The list shows the video, its folder, the score, and the extra file count.
In the window every row has a tick. In the text mode you type numbers such as
1,3,5 or 2-4. Nothing moves before you confirm.

8. Move
Each file moves with the Windows API (MoveFileExW) and a \\?\ long-path prefix,
so long names and names in other alphabets work. The program never overwrites:
a name that already exists in the target folder is an error, not a replace.
A video that fails keeps its subtitles beside it.
The Dry run button and the -DryRun switch show the plan and write DRY lines
to the log without touching any file. The Cancel button stops a scan or a move
between files; files already moved stay moved.

9. Write the log
The log move_log_YYYYMMDD_HHMMSS.txt goes inside the new folder that the run made.
When the run makes no new folder, it goes in the scanned folder.
One line per file: MOVED old -> new, or FAILED old -> new : reason.
Use the log to move files back by hand. There is no automatic undo.

10. Settings and the last folder
Settings are saved in settings.json beside the program when you press Save, and
loaded at the next start. Restore defaults deletes that file. The last scanned
folder is saved there too and shown when the window opens again.
'@
}

# The part of the Settings page that is not editable.
function Get-SettingsInfoText {
    $c = $script:Config
    $sameName = 'No (subtitle files only)'
    if ($c.MoveAllSameName) { $sameName = 'Yes (every file with the same name)' }
    $newFolder = 'No'
    if ($c.CreateFolder) { $newFolder = 'Yes (named after the video)' }
    $matchByName = 'No (same name only)'
    if ($c.MatchCompanions) { $matchByName = 'Yes (tags are allowed)' }
@"
$($c.SubExts.Count) subtitle formats move with a video. Language filter: A = all names, R = Arabic letters, E = no Arabic letters.
Log: move_log_YYYYMMDD_HHMMSS.txt inside the new folder (or in the scanned folder if no new folder was made), one line per file (MOVED or FAILED).
"@
}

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
$script:showBanner = $false
$script:bannerRows = 2   # one short title line + 1 blank line
$perPage = 10       # how many matches are shown per page

# The wide banner needs a real console that is wide enough. Call this before the text screen.
function Initialize-Banner {
    $script:showBanner = $hasConsole -and ($consoleWidth -ge $bannerWidth)
    if ($script:showBanner) { $script:bannerRows = 8 } else { $script:bannerRows = 2 }
}

function Draw-Banner {
    if (-not $hasConsole) { return }
    $l = [Console]::CursorLeft; $t = [Console]::CursorTop
    [Console]::SetCursorPosition(0, 0)
    if ($script:showBanner) {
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
    # Read-Host gives $null when the input ends. Return an empty text instead.
    if (-not $hasConsole) { return [string](Read-Host) }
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

# ================= Window mode (WinForms, inside PowerShell) =================
function Show-Gui {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    [Windows.Forms.Application]::EnableVisualStyles()

    Load-Settings
    $script:cancelRequested = $false
    $script:closingAfterStop = $false
    $script:bgHandle = $null   # plan 3.3: the background scan/move handle (null when idle)
    $script:workTimer = $null

    $ui = @{}
    $script:ui = $ui
    $script:lastScan = $null
    $script:lastLog = $null

    $font      = New-Object Drawing.Font('Segoe UI', 9)
    $boldFont  = New-Object Drawing.Font('Segoe UI', 15, [Drawing.FontStyle]::Bold)
    $gray      = [Drawing.Color]::FromArgb(92, 100, 112)
    $darkBlue  = [Drawing.Color]::FromArgb(24, 45, 74)

    $form = New-Object Windows.Forms.Form
    $form.Text          = 'Move Videos and Subtitles'
    $form.ClientSize    = New-Object Drawing.Size(964, 620)
    $form.MinimumSize   = New-Object Drawing.Size(800, 540)
    $form.StartPosition = 'CenterScreen'
    $form.Font          = $font
    $form.BackColor     = [Drawing.Color]::FromArgb(246, 247, 249)
    # The window uses Mina.ico beside the script, or the icon inside the .exe.
    try {
        $icoFile = Join-Path $PSScriptRoot 'Mina.ico'
        $exeName = [IO.Path]::GetFileNameWithoutExtension([Windows.Forms.Application]::ExecutablePath)
        if (Test-Path -LiteralPath $icoFile) { $form.Icon = New-Object Drawing.Icon $icoFile }
        elseif ($exeName -ne 'powershell') { $form.Icon = [Drawing.Icon]::ExtractAssociatedIcon([Windows.Forms.Application]::ExecutablePath) }
    } catch {}
    $ui.Form = $form

    $title = New-Object Windows.Forms.Label
    $title.Text      = 'Move Videos and Subtitles'
    $title.Font      = $boldFont
    $title.ForeColor = $darkBlue
    $title.AutoSize  = $true
    $title.Location  = New-Object Drawing.Point(12, 8)
    $form.Controls.Add($title)

    $sub = New-Object Windows.Forms.Label
    $sub.Text      = 'Videos go into the folder that matches their name. A subtitle moves only with its video.'
    $sub.ForeColor = $gray
    $sub.AutoSize  = $true
    $sub.Location  = New-Object Drawing.Point(14, 40)
    $form.Controls.Add($sub)

    $lblFolder = New-Object Windows.Forms.Label
    $lblFolder.Text     = 'Folder:'
    $lblFolder.AutoSize = $true
    $lblFolder.Location = New-Object Drawing.Point(14, 78)
    $form.Controls.Add($lblFolder)

    $txtFolder = New-Object Windows.Forms.TextBox
    $txtFolder.Location = New-Object Drawing.Point(78, 75)
    $txtFolder.Size     = New-Object Drawing.Size(784, 25)
    $txtFolder.Anchor   = 'Top,Left,Right'
    $txtFolder.Text     = [string]$env:BATDIR
    $lastFolder = Get-LastFolder
    if ($lastFolder -and (Test-Path -LiteralPath $lastFolder -PathType Container)) { $txtFolder.Text = $lastFolder }
    $ui.TxtFolder = $txtFolder
    $form.Controls.Add($txtFolder)

    $btnBrowse = New-Object Windows.Forms.Button
    $btnBrowse.Text     = 'Browse...'
    $btnBrowse.Location = New-Object Drawing.Point(870, 74)
    $btnBrowse.Size     = New-Object Drawing.Size(82, 28)
    $btnBrowse.Anchor   = 'Top,Right'
    $ui.BtnBrowse = $btnBrowse
    $form.Controls.Add($btnBrowse)

    $grpMode = New-Object Windows.Forms.GroupBox
    $grpMode.Text     = 'Which video names should be read?'
    $grpMode.Location = New-Object Drawing.Point(14, 112)
    $grpMode.Size     = New-Object Drawing.Size(470, 58)
    $form.Controls.Add($grpMode)

    $rbAll = New-Object Windows.Forms.RadioButton
    $rbAll.Text     = 'All languages'
    $rbAll.AutoSize = $true
    $rbAll.Location = New-Object Drawing.Point(14, 24)
    $rbAll.Checked  = $true
    $grpMode.Controls.Add($rbAll)
    $ui.RbAll = $rbAll

    $rbArabic = New-Object Windows.Forms.RadioButton
    $rbArabic.Text     = 'Arabic only'
    $rbArabic.AutoSize = $true
    $rbArabic.Location = New-Object Drawing.Point(140, 24)
    $grpMode.Controls.Add($rbArabic)
    $ui.RbArabic = $rbArabic

    $rbOther = New-Object Windows.Forms.RadioButton
    $rbOther.Text     = 'Non-Arabic only'
    $rbOther.AutoSize = $true
    $rbOther.Location = New-Object Drawing.Point(260, 24)
    $grpMode.Controls.Add($rbOther)
    $ui.RbOther = $rbOther

    $btnScan = New-Object Windows.Forms.Button
    $btnScan.Text     = 'Scan'
    $btnScan.Location = New-Object Drawing.Point(498, 124)
    $btnScan.Size     = New-Object Drawing.Size(120, 34)
    $btnScan.Font     = New-Object Drawing.Font('Segoe UI', 9, [Drawing.FontStyle]::Bold)
    $ui.BtnScan = $btnScan
    $form.Controls.Add($btnScan)

    $lblInfo = New-Object Windows.Forms.Label
    $lblInfo.Location = New-Object Drawing.Point(14, 180)
    $lblInfo.Size     = New-Object Drawing.Size(936, 34)
    $lblInfo.Anchor   = 'Top,Left,Right'
    $lblInfo.ForeColor = $gray
    $lblInfo.Text     = 'Choose a folder, then press Scan.'
    $ui.LblInfo = $lblInfo
    $form.Controls.Add($lblInfo)

    $lv = New-Object Windows.Forms.ListView
    $lv.Location      = New-Object Drawing.Point(14, 220)
    $lv.Size          = New-Object Drawing.Size(936, 300)
    $lv.Anchor        = 'Top,Bottom,Left,Right'
    $lv.View          = 'Details'
    $lv.CheckBoxes    = $true
    $lv.FullRowSelect = $true
    $lv.HideSelection = $false
    $lv.HeaderStyle   = 'Nonclickable'
    $lv.BackColor     = [Drawing.Color]::White
    [void]$lv.Columns.Add('Video', 330)
    [void]$lv.Columns.Add('Folder', 300)
    [void]$lv.Columns.Add('Score', 70)
    [void]$lv.Columns.Add('Extra', 80)
    $ui.Lv = $lv
    $lv.Add_MouseClick({
        param($sender, $e)
        if ($e.Button -ne 'Left') { return }
        if ($e.X -lt 28) { return }   # the tick box: let the user tick or untick without opening the picker
        $hit = $lv.HitTest($e.Location)
        if (-not $hit -or -not $hit.Item) { return }
        $it = $hit.Item.Tag
        if ($it -and $it.Tie) { & $script:ui.TiePick $hit.Item }
    })
    $form.Controls.Add($lv)

    $bannerTimer = New-Object Windows.Forms.Timer
    $bannerTimer.Interval = 150
    $bannerTimer.Add_Tick({
        if ($script:ui.ProgressBar -and $bannerTimer.Enabled) {
            $u = $script:ui
            try { $u.ProgressBar.PerformStep() } catch {}
        }
    })
    $bannerTimer.Enabled = $false
    $ui.ProgressTimer = $bannerTimer

    # Plan 3.3: the worker timer. It reads the background token (done/total) and
    # paints the bar, so the window keeps answering while the scan/move runs.
    $workTimer = New-Object Windows.Forms.Timer
    $workTimer.Interval = 100
    $script:workTimer = $workTimer
    $ui.WorkTimer = $workTimer
    $workTimer.Add_Tick({
        $h = $script:bgHandle
        if (-not $h) { return }
        $u = $script:ui
        try {
            $tok = $h.Token
            if ($tok.Total -gt 0) {
                if ($u.ProgressBar.Maximum -ne $tok.Total) { $u.ProgressBar.Maximum = $tok.Total }
                $u.ProgressBar.Value = [math]::Min([int]$tok.Done, $u.ProgressBar.Maximum)
            }
            $res = Get-BackgroundResult $h
            if (-not $res.Finished) { return }
            # The worker is done. Stop the poll timer and hand the result to the closer.
            # When the user closed the window, skip the result message and close.
            $workTimer.Stop()
            $closer = $script:bgCloser
            $script:bgHandle = $null
            $script:bgCloser = $null
            if (-not $script:closingAfterStop) {
                if ($closer) { & $closer $res $h }
            } else {
                try { $form.Close() } catch {}
            }
        } catch {}
    })

    $prog = New-Object Windows.Forms.ProgressBar
    $prog.Location = New-Object Drawing.Point(14, 506)
    $prog.Size     = New-Object Drawing.Size(936, 16)
    $prog.Anchor   = 'Bottom,Left,Right'
    $prog.Minimum  = 0
    $prog.Maximum  = 100
    $prog.Value    = 0
    $ui.ProgressBar = $prog
    $form.Controls.Add($prog)

    $lblStatus = New-Object Windows.Forms.Label
    $lblStatus.Location  = New-Object Drawing.Point(14, 528)
    $lblStatus.Size      = New-Object Drawing.Size(936, 20)
    $lblStatus.Anchor    = 'Bottom,Left,Right'
    $lblStatus.ForeColor = $darkBlue
    $lblStatus.Text      = 'Ready.'
    $ui.LblStatus = $lblStatus
    $form.Controls.Add($lblStatus)

    $btnAll = New-Object Windows.Forms.Button
    $btnAll.Text     = 'Check all'
    $btnAll.Location = New-Object Drawing.Point(14, 556)
    $btnAll.Size     = New-Object Drawing.Size(96, 32)
    $btnAll.Anchor   = 'Bottom,Left'
    $ui.BtnAll = $btnAll
    $form.Controls.Add($btnAll)

    $btnNone = New-Object Windows.Forms.Button
    $btnNone.Text     = 'Uncheck all'
    $btnNone.Location = New-Object Drawing.Point(118, 556)
    $btnNone.Size     = New-Object Drawing.Size(106, 32)
    $btnNone.Anchor   = 'Bottom,Left'
    $ui.BtnNone = $btnNone
    $form.Controls.Add($btnNone)

    $btnMove = New-Object Windows.Forms.Button
    $btnMove.Text     = 'Move checked'
    $btnMove.Location = New-Object Drawing.Point(232, 556)
    $btnMove.Size     = New-Object Drawing.Size(120, 32)
    $btnMove.Anchor   = 'Bottom,Left'
    $btnMove.Font     = New-Object Drawing.Font('Segoe UI', 9, [Drawing.FontStyle]::Bold)
    $ui.BtnMove = $btnMove
    $form.Controls.Add($btnMove)

    $btnLog = New-Object Windows.Forms.Button
    $btnLog.Text     = 'Open log'
    $btnLog.Location = New-Object Drawing.Point(360, 556)
    $btnLog.Size     = New-Object Drawing.Size(96, 32)
    $btnLog.Anchor   = 'Bottom,Left'
    $btnLog.Enabled  = $false
    $ui.BtnLog = $btnLog
    $form.Controls.Add($btnLog)

    $btnDry = New-Object Windows.Forms.Button
    $btnDry.Text     = 'Dry run'
    $btnDry.Location = New-Object Drawing.Point(464, 556)
    $btnDry.Size     = New-Object Drawing.Size(110, 32)
    $btnDry.Anchor   = 'Bottom,Left'
    $ui.BtnDry = $btnDry
    $form.Controls.Add($btnDry)

    $btnCancel = New-Object Windows.Forms.Button
    $btnCancel.Text     = 'Cancel'
    $btnCancel.Location = New-Object Drawing.Point(582, 556)
    $btnCancel.Size     = New-Object Drawing.Size(84, 32)
    $btnCancel.Anchor   = 'Bottom,Left'
    $btnCancel.Enabled  = $false
    $ui.BtnCancel = $btnCancel
    $form.Controls.Add($btnCancel)

    $btnClose = New-Object Windows.Forms.Button
    $btnClose.Text     = 'Close'
    $btnClose.Location = New-Object Drawing.Point(868, 556)
    $btnClose.Size     = New-Object Drawing.Size(82, 32)
    $btnClose.Anchor   = 'Bottom,Right'
    $ui.BtnClose = $btnClose
    $form.Controls.Add($btnClose)

    $btnSettings = New-Object Windows.Forms.Button
    $btnSettings.Text     = 'Settings'
    $btnSettings.Location = New-Object Drawing.Point(764, 556)
    $btnSettings.Size     = New-Object Drawing.Size(96, 32)
    $btnSettings.Anchor   = 'Bottom,Right'
    $ui.BtnSettings = $btnSettings
    $form.Controls.Add($btnSettings)

    # ---- actions ----
    # Starts one background job and finishes $closer(result, handle) on the UI thread
    # when the worker ends. The window stays alive in between (plan 3.3).
    $startBg = {
        param($workBody, $planValue, $pathValue, $modeValue, $dryRunValue, $closer)
        $u = $script:ui
        if ($script:bgHandle) { return }
        try {
            $h = Start-BackgroundWork $workBody $planValue $pathValue $modeValue $dryRunValue
        } catch {
            [Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Move Videos', 'OK', 'Error') | Out-Null
            return
        }
        $script:bgHandle = $h
        $script:bgCloser = $closer
        $u.BtnCancel.Enabled = $true
        $script:workTimer.Start()
    }
    $ui.StartBg = $startBg

    $closeScan = {
        param($res, $h)
        $u = $script:ui
        $u.BtnScan.Enabled = $true
        $u.BtnBrowse.Enabled = $true
        $u.BtnCancel.Enabled = $false
        try { Stop-BackgroundWork $h } catch {}
        if ($res.Error) {
            $u.LblInfo.Text = ''
            if ($res.Error -match 'cancelled') {
                $u.LblStatus.Text = 'Scan cancelled. Nothing moved.'
            } else {
                $u.LblStatus.Text = 'Could not read the folder.'
                [Windows.Forms.MessageBox]::Show($res.Error, 'Move Videos', 'OK', 'Error') | Out-Null
            }
            return
        }
        $scan = $null
        if ($res.Output -and @($res.Output).Count -ge 1) { $scan = @($res.Output)[0] }
        if (-not $scan) {
            $u.LblStatus.Text = 'Could not read the folder.'
            $u.LblInfo.Text = ''
            return
        }
        $script:lastScan = $scan
        foreach ($item in $scan.Plan) {
            $extra = ''
            if ($item.IsSub) { $extra = 'sub only' } elseif ($item.Extra.Count -gt 0) { $extra = '+' + $item.Extra.Count }
            $scoreText = [string]$item.Score + '%'
            if ($item.IsNew) { $scoreText = 'new' }
            elseif ($item.Tie) { $scoreText = 'tie' }   # plan 2.2: click the row to pick a folder
            $row = New-Object Windows.Forms.ListViewItem([string]$item.Video.Name)
            [void]$row.SubItems.Add([string]$item.Folder.Name)
            [void]$row.SubItems.Add($scoreText)
            [void]$row.SubItems.Add($extra)
            $row.Tag = $item
            $row.Checked = $true
            [void]$u.Lv.Items.Add($row)
        }
        $u.LblInfo.Text = "Folder: $($scan.Path)`r`nVideos read: $($scan.Videos)   |   Skipped by filter: $($scan.Skipped)   |   Folders: $($scan.Folders)   |   Subtitle files: $($scan.SubFiles) (will move: $($scan.SubWillMove))"
        Set-LastFolder $scan.Path
        try { Save-Settings } catch {}
        $newCount = @($scan.Plan | Where-Object { $_.IsNew }).Count
        $newText = ''
        if ($newCount -gt 0) { $newText = " $newCount new folder(s) will be made." }
        if ($scan.Plan.Count -eq 0) {
            $u.LblStatus.Text = 'Nothing to move.'
        } elseif ($scan.NoMatch.Count -gt 0) {
            $u.LblStatus.Text = "$($scan.Plan.Count) match(es) ready.$newText $($scan.NoMatch.Count) video(s) have no matching folder. Clear the ticks you do not want, then press Move checked."
        } else {
            $u.LblStatus.Text = "$($scan.Plan.Count) match(es) ready.$newText Clear the ticks you do not want, then press Move checked."
        }
    }

    $onScan = {
        $u = $script:ui
        $path = $u.TxtFolder.Text.Trim()
        if (-not $path) {
            [Windows.Forms.MessageBox]::Show('Choose a folder first.', 'Move Videos', 'OK', 'Warning') | Out-Null
            return
        }
        if ($script:bgHandle) { return }
        # Plan 5.5: a sensitive folder needs an explicit Yes before the scan starts.
        if (Test-SensitiveFolder $path) {
            $warn = "This folder is sensitive:`r`n`r`n$path`r`n`r`nIt is the Windows folder, a drive root, or the user folder.`r`nScan it anyway?"
            $answer = [Windows.Forms.MessageBox]::Show($warn, 'Move Videos', 'YesNo', 'Warning')
            if ($answer -ne 'Yes') { return }
        }
        $mode = 'A'
        if ($u.RbArabic.Checked) { $mode = 'R' } elseif ($u.RbOther.Checked) { $mode = 'E' }
        $u.BtnScan.Enabled = $false
        $u.BtnBrowse.Enabled = $false
        $u.Lv.Items.Clear()
        $u.LblStatus.Text = 'Reading the folder...'
        $u.ProgressBar.Value = 0
        $u.ProgressBar.Maximum = 100
        & $script:ui.StartBg $script:ScanWorkBody $null $path $mode $false $closeScan
    }

    $onTiePick = {
        param($row)
        $item = $row.Tag
        if (-not $item.Tie) { return }
        $names = @($item.TieFolders | ForEach-Object { $_.Name })
        $dlg = New-Object Windows.Forms.Form
        $dlg.Text = 'Two folders match. Pick one.'
        $dlg.StartPosition = 'CenterParent'
        $dlg.FormBorderStyle = 'FixedDialog'
        $dlg.MaximizeBox = $false
        $dlg.MinimizeBox = $false
        $dlg.ClientSize = New-Object Drawing.Size(420, 110)
        $dlg.Font = $script:ui.Form.Font
        $lst = New-Object Windows.Forms.ListBox
        $lst.Location = New-Object Drawing.Point(12, 12)
        $lst.Size = New-Object Drawing.Size(396, 52)
        foreach ($n in $names) { [void]$lst.Items.Add($n) }
        $lst.SelectedIndex = 0
        $dlg.Controls.Add($lst)
        $btnOk = New-Object Windows.Forms.Button
        $btnOk.Text = 'Pick this folder'
        $btnOk.Size = New-Object Drawing.Size(140, 30)
        $btnOk.Location = New-Object Drawing.Point(12, 72)
        $dlg.Controls.Add($btnOk)
        $script:tiePicked = $null
        $btnOk.Add_Click({
            if ($lst.SelectedIndex -ge 0) { $script:tiePicked = $item.TieFolders[$lst.SelectedIndex] }
            $dlg.DialogResult = 'OK'
            $dlg.Close()
        })
        $lst.Add_DoubleClick({ if ($lst.SelectedIndex -ge 0) { $script:tiePicked = $item.TieFolders[$lst.SelectedIndex] }; $dlg.DialogResult = 'OK'; $dlg.Close() })
        [void]$dlg.ShowDialog($script:ui.Form)
        $dlg.Dispose()
        if ($script:tiePicked) {
            $item.Folder = $script:tiePicked
            $item.Tie = $false
            $item.TieFolders = @()
            $row.SubItems[1].Text = [string]$item.Folder.Name
            $row.SubItems[2].Text = [string]$item.Score + '%'
        }
    }
    $onBrowse = {
        $u = $script:ui
        $dlg = New-Object Windows.Forms.FolderBrowserDialog
        $dlg.Description = 'Folder with the videos and their folders'
        $dlg.ShowNewFolderButton = $false
        if ($u.TxtFolder.Text -and (Test-Path -LiteralPath $u.TxtFolder.Text)) { $dlg.SelectedPath = $u.TxtFolder.Text }
        if ($dlg.ShowDialog() -eq 'OK') {
            $u.TxtFolder.Text = $dlg.SelectedPath
            & $script:ui.Scan
        }
        $dlg.Dispose()
    }

    $makeMove = {
        param($dryRun)
        $u = $script:ui
        if (-not $script:lastScan) {
            [Windows.Forms.MessageBox]::Show('Press Scan first.', 'Move Videos', 'OK', 'Information') | Out-Null
            return
        }
        $chosen = @()
        $tiedRows = @()
        foreach ($row in $u.Lv.Items) {
            if (-not $row.Checked) { continue }
            if ($row.Tag.Tie) { $tiedRows += $row } else { $chosen += $row.Tag }
        }
        if ($tiedRows.Count -gt 0) {
            # Ask for a folder for each tied row before anything moves. The user can also cancel.
            foreach ($tiedRow in $tiedRows) {
                & $script:ui.TiePick $tiedRow
                if ($tiedRow.Tag.Tie) {
                    # still tied: the user closed the picker without a pick, so stop and move nothing
                    return
                }
                $chosen += $tiedRow.Tag
            }
        }
        if ($chosen.Count -eq 0) {
            [Windows.Forms.MessageBox]::Show('No file is ticked.', 'Move Videos', 'OK', 'Information') | Out-Null
            return
        }
        if ($dryRun) {
            $u.BtnDry.Enabled = $false
            $u.LblStatus.Text = 'Checking without moving...'
            $u.ProgressBar.Value = 0
            $u.ProgressBar.Maximum = 100
            $closeDry = {
                param($res, $hh)
                $uu = $script:ui
                $uu.BtnDry.Enabled = $true
                $uu.BtnCancel.Enabled = $false
                $errText = $null
                if ($res.Error) { $errText = $res.Error } else {
                    try { Stop-BackgroundWork $hh } catch {}
                }
                if ($errText) {
                    [Windows.Forms.MessageBox]::Show($errText, 'Move Videos', 'OK', 'Error') | Out-Null
                    return
                }
                $rr = $null
                if ($res.Output -and @($res.Output).Count -ge 1) { $rr = @($res.Output)[0] }
                if (-not $rr) {
                    [Windows.Forms.MessageBox]::Show('No result from the check.', 'Move Videos', 'OK', 'Error') | Out-Null
                    return
                }
                $planned = $rr.Ok + $rr.ExtraOk
                $msg = "Dry run: nothing moved.`r`n`r`nPlanned videos: $($rr.Ok)   Planned extra files: $($rr.ExtraOk)"
                if ($rr.Cancelled) { $msg += "`r`n`r`nCancelled before the end. $planned file(s) were planned before the stop." }
                if ($rr.LogPath) {
                    $msg += "`r`n`r`nPlan log (DRY lines): $($rr.LogPath)"
                    $script:lastLog = $rr.LogPath
                    $uu.BtnLog.Enabled = $true
                }
                [Windows.Forms.MessageBox]::Show($msg, 'Move Videos', 'OK', 'Information') | Out-Null
            }
            & $script:ui.StartBg $script:MoveWorkBody $chosen $script:lastScan.Path 'A' $true $closeDry
            return
        }
        $answer = [Windows.Forms.MessageBox]::Show(
            "Move $($chosen.Count) item(s)?`r`n`r`nThis MOVES the files. There is no automatic undo.`r`nUse the log file to move them back.",
            'Move Videos', 'YesNo', 'Warning')
        if ($answer -ne 'Yes') { return }
        $u.BtnMove.Enabled = $false
        $u.LblStatus.Text = 'Moving...'
        $u.ProgressBar.Value = 0
        $u.ProgressBar.Maximum = 100
        $closeMove = {
            param($res, $hh)
            $uu = $script:ui
            $uu.BtnMove.Enabled = $true
            $uu.BtnCancel.Enabled = $false
            if ($res.Error) {
                try { Stop-BackgroundWork $hh } catch {}
                [Windows.Forms.MessageBox]::Show($res.Error, 'Move Videos', 'OK', 'Error') | Out-Null
                return
            }
            try { Stop-BackgroundWork $hh } catch {}
            $rr = $null
            if ($res.Output -and @($res.Output).Count -ge 1) { $rr = @($res.Output)[0] }
            if (-not $rr) {
                [Windows.Forms.MessageBox]::Show('No result from the move.', 'Move Videos', 'OK', 'Error') | Out-Null
                return
            }
            $msg = "Videos moved: $($rr.Ok)   Failed: $($rr.Fail)`r`nSubtitle/extra files moved: $($rr.ExtraOk)   Failed: $($rr.ExtraFail)"
            if ($rr.Cancelled) { $msg += "`r`n`r`nCancelled: the files after the stop stay where they are." }
            if ($rr.LogPath) {
                $msg += "`r`n`r`nLog file: $($rr.LogPath)"
                $script:lastLog = $rr.LogPath
                $uu.BtnLog.Enabled = $true
            }
            if ($rr.Errors -and $rr.Errors.Count -gt 0) {
                $totalErr = $rr.Errors.Count
                $shown = @($rr.Errors | Select-Object -First 8)
                $lines = @($shown | ForEach-Object { "$($_.File): $($_.Message)" })
                $msg += "`r`n`r`nProblems ($totalErr total):`r`n" + ($lines -join "`r`n")
                if ($totalErr -gt $shown.Count) { $msg += "`r`n... and $($totalErr - $shown.Count) more. The full list is in the log." }
            }
            [Windows.Forms.MessageBox]::Show($msg, 'Move Videos', 'OK', 'Information') | Out-Null
            & $script:ui.Scan
        }
        & $script:ui.StartBg $script:MoveWorkBody $chosen $script:lastScan.Path 'A' $false $closeMove
    }
    $onMove = { & $makeMove $false }
    $onDry = { & $makeMove $true }
    $onCancel = {
        $script:cancelRequested = $true
        if ($script:bgHandle) { Request-Cancel $script:bgHandle.Token }
        if ($script:ui.LblStatus) { $script:ui.LblStatus.Text = 'Cancelling...' }
    }

    $onCheckAll = {
        foreach ($row in $script:ui.Lv.Items) { $row.Checked = $true }
    }
    $onCheckNone = {
        foreach ($row in $script:ui.Lv.Items) { $row.Checked = $false }
    }
    $onOpenLog = {
        if ($script:lastLog -and (Test-Path -LiteralPath $script:lastLog)) {
            try { Start-Process -FilePath $script:lastLog } catch {
                [Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Move Videos', 'OK', 'Error') | Out-Null
            }
        }
    }
    # Safe close button: ask to stop the work and let FormClosing handle it.
    $onClose = { $script:ui.Form.Close() }

    # Settings window: the steps in the top box, the editable values below it.
    $onSettings = {
        $dlg = New-Object Windows.Forms.Form
        $dlg.Text            = 'Settings'
        $dlg.ClientSize      = New-Object Drawing.Size(820, 630)
        $dlg.StartPosition   = 'CenterParent'
        $dlg.FormBorderStyle = 'FixedDialog'
        $dlg.MaximizeBox     = $false
        $dlg.MinimizeBox     = $false
        $dlg.Font            = $script:ui.Form.Font
        $dlg.BackColor       = [Drawing.Color]::FromArgb(246, 247, 249)

        $mono  = New-Object Drawing.Font('Consolas', 9)
        $small = New-Object Drawing.Font('Segoe UI', 8)
        $gray  = [Drawing.Color]::FromArgb(92, 100, 112)

        $grpHow = New-Object Windows.Forms.GroupBox
        $grpHow.Text     = 'How it works'
        $grpHow.Location = New-Object Drawing.Point(12, 10)
        $grpHow.Size     = New-Object Drawing.Size(796, 266)
        $dlg.Controls.Add($grpHow)

        $txtHow = New-Object Windows.Forms.TextBox
        $txtHow.Multiline  = $true
        $txtHow.ReadOnly   = $true
        $txtHow.TabStop    = $false
        $txtHow.ScrollBars = 'Vertical'
        $txtHow.WordWrap   = $false
        $txtHow.Location   = New-Object Drawing.Point(12, 22)
        $txtHow.Size       = New-Object Drawing.Size(772, 232)
        $txtHow.Font       = $mono
        $txtHow.BackColor  = [Drawing.Color]::White
        $txtHow.Text       = Get-HowItWorksText
        $grpHow.Controls.Add($txtHow)

        # Two boxes: the rules on the left, the file types on the right.
        $grpSet = New-Object Windows.Forms.GroupBox
        $grpSet.Text     = 'Values'
        $grpSet.Location = New-Object Drawing.Point(12, 284)
        $grpSet.Size     = New-Object Drawing.Size(796, 282)
        $dlg.Controls.Add($grpSet)

        $grpRule = New-Object Windows.Forms.GroupBox
        $grpRule.Text     = 'Matching and moving'
        $grpRule.Location = New-Object Drawing.Point(14, 22)
        $grpRule.Size     = New-Object Drawing.Size(378, 190)
        $grpSet.Controls.Add($grpRule)

        $lblScore = New-Object Windows.Forms.Label
        $lblScore.Text     = 'Minimum match score (1-100):'
        $lblScore.AutoSize = $true
        $lblScore.Location = New-Object Drawing.Point(14, 31)
        $grpRule.Controls.Add($lblScore)

        $txtScore = New-Object Windows.Forms.TextBox
        $txtScore.Location = New-Object Drawing.Point(204, 28)
        $txtScore.Size     = New-Object Drawing.Size(64, 25)
        $txtScore.Text     = [string][int]($script:Config.Threshold * 100)
        $grpRule.Controls.Add($txtScore)

        $chkMatch = New-Object Windows.Forms.CheckBox
        $chkMatch.Text     = 'Match subtitles and pictures by name score'
        $chkMatch.AutoSize = $true
        $chkMatch.Location = New-Object Drawing.Point(14, 62)
        $chkMatch.Checked  = [bool]$script:Config.MatchCompanions
        $grpRule.Controls.Add($chkMatch)

        $chkSame = New-Object Windows.Forms.CheckBox
        $chkSame.Text     = 'Move every file with the same name'
        $chkSame.AutoSize = $true
        $chkSame.Location = New-Object Drawing.Point(14, 90)
        $chkSame.Checked  = [bool]$script:Config.MoveAllSameName
        $grpRule.Controls.Add($chkSame)

        $chkNew = New-Object Windows.Forms.CheckBox
        $chkNew.Text     = 'Make a folder when no folder matches'
        $chkNew.AutoSize = $true
        $chkNew.Location = New-Object Drawing.Point(14, 118)
        $chkNew.Checked  = [bool]$script:Config.CreateFolder
        $grpRule.Controls.Add($chkNew)

        $lblRuleHint = New-Object Windows.Forms.Label
        $lblRuleHint.Text     = 'With the name-score rule, a subtitle or a picture keeps its video even when its name has tags, for example [Arabic] ... [site.com].srt.'
        $lblRuleHint.AutoSize = $false
        $lblRuleHint.Size     = New-Object Drawing.Size(350, 44)
        $lblRuleHint.Location = New-Object Drawing.Point(14, 144)
        $lblRuleHint.Font     = $small
        $lblRuleHint.ForeColor = $gray
        $grpRule.Controls.Add($lblRuleHint)

        $grpType = New-Object Windows.Forms.GroupBox
        $grpType.Text     = 'File types'
        $grpType.Location = New-Object Drawing.Point(404, 22)
        $grpType.Size     = New-Object Drawing.Size(378, 190)
        $grpSet.Controls.Add($grpType)

        $lblExts = New-Object Windows.Forms.Label
        $lblExts.Text     = 'Video extensions:'
        $lblExts.AutoSize = $true
        $lblExts.Location = New-Object Drawing.Point(14, 26)
        $grpType.Controls.Add($lblExts)

        $txtExts = New-Object Windows.Forms.TextBox
        $txtExts.Location = New-Object Drawing.Point(14, 48)
        $txtExts.Size     = New-Object Drawing.Size(350, 25)
        $txtExts.Text     = ($script:Config.Exts -join ' ')
        $grpType.Controls.Add($txtExts)

        $lblImg = New-Object Windows.Forms.Label
        $lblImg.Text     = 'Picture extensions (empty = pictures do not move):'
        $lblImg.AutoSize = $true
        $lblImg.Location = New-Object Drawing.Point(14, 84)
        $grpType.Controls.Add($lblImg)

        $txtImg = New-Object Windows.Forms.TextBox
        $txtImg.Location = New-Object Drawing.Point(14, 106)
        $txtImg.Size     = New-Object Drawing.Size(350, 25)
        $txtImg.Text     = ($script:Config.ImgExts -join ' ')
        $grpType.Controls.Add($txtImg)

        $lblTypeHint = New-Object Windows.Forms.Label
        $lblTypeHint.Text     = 'Write the values with a space between them. You can write a value with or without the dot.'
        $lblTypeHint.AutoSize = $false
        $lblTypeHint.Size     = New-Object Drawing.Size(350, 44)
        $lblTypeHint.Location = New-Object Drawing.Point(14, 144)
        $lblTypeHint.Font     = $small
        $lblTypeHint.ForeColor = $gray
        $grpType.Controls.Add($lblTypeHint)

        $lblSaveInfo = New-Object Windows.Forms.Label
        $lblSaveInfo.Text      = 'Press Save, then Scan again.'
        $lblSaveInfo.AutoSize  = $true
        $lblSaveInfo.Location  = New-Object Drawing.Point(16, 238)
        $lblSaveInfo.ForeColor = $gray
        $grpSet.Controls.Add($lblSaveInfo)

        $btnSave = New-Object Windows.Forms.Button
        $btnSave.Text     = 'Save'
        $btnSave.Size     = New-Object Drawing.Size(94, 32)
        $btnSave.Location = New-Object Drawing.Point(688, 230)
        $btnSave.Font     = New-Object Drawing.Font('Segoe UI', 9, [Drawing.FontStyle]::Bold)
        $grpSet.Controls.Add($btnSave)

        $btnReset = New-Object Windows.Forms.Button
        $btnReset.Text     = 'Restore defaults'
        $btnReset.Size     = New-Object Drawing.Size(150, 32)
        $btnReset.Location = New-Object Drawing.Point(530, 230)
        $grpSet.Controls.Add($btnReset)

        $lblInfo = New-Object Windows.Forms.Label
        $lblInfo.Text      = Get-SettingsInfoText
        $lblInfo.AutoSize  = $false
        $lblInfo.Size      = New-Object Drawing.Size(672, 34)
        $lblInfo.Location  = New-Object Drawing.Point(16, 576)
        $lblInfo.Font      = New-Object Drawing.Font('Segoe UI', 8.25)
        $lblInfo.ForeColor = $gray
        $dlg.Controls.Add($lblInfo)

        $onSave = {
            $pct = 0
            if (-not [int]::TryParse($txtScore.Text.Trim(), [ref]$pct) -or $pct -lt 1 -or $pct -gt 100) {
                [Windows.Forms.MessageBox]::Show('The score must be a whole number from 1 to 100.', 'Settings', 'OK', 'Warning') | Out-Null
                return
            }
            $list = @($txtExts.Text -split '[\s,;]+' | Where-Object { $_ } | ForEach-Object {
                $e = $_.ToLower()
                if (-not $e.StartsWith('.')) { $e = '.' + $e }
                $e
            })
            if ($list.Count -eq 0) {
                [Windows.Forms.MessageBox]::Show('Type at least one video extension, for example .mp4 .mkv', 'Settings', 'OK', 'Warning') | Out-Null
                return
            }
            $imgList = @($txtImg.Text -split '[\s,;]+' | Where-Object { $_ } | ForEach-Object {
                $i = $_.ToLower()
                if (-not $i.StartsWith('.')) { $i = '.' + $i }
                $i
            })
            $script:Config.Threshold       = $pct / 100
            $script:Config.Exts            = @($list)
            $script:Config.ImgExts         = @($imgList)
            $script:Config.MoveAllSameName = [bool]$chkSame.Checked
            $script:Config.CreateFolder    = [bool]$chkNew.Checked
            $script:Config.MatchCompanions = [bool]$chkMatch.Checked
            try { Save-Settings } catch {}
            $lblSaveInfo.Text = 'Saved. The next Scan uses these values.'
        }
        $btnSave.Add_Click($onSave)

        $onReset = {
            Remove-SettingsFile
            Reset-ConfigToDefaults
            $txtScore.Text = [string][int](0.75 * 100)
            $txtExts.Text = ($script:Config.Exts -join ' ')
            $txtImg.Text = ($script:Config.ImgExts -join ' ')
            $chkMatch.Checked = [bool]$script:Config.MatchCompanions
            $chkSame.Checked = [bool]$script:Config.MoveAllSameName
            $chkNew.Checked = [bool]$script:Config.CreateFolder
            $lblSaveInfo.Text = 'Defaults restored. Press Save, then Scan again.'
        }
        $btnReset.Add_Click($onReset)

        $btnOk = New-Object Windows.Forms.Button
        $btnOk.Text     = 'Close'
        $btnOk.Size     = New-Object Drawing.Size(90, 30)
        $btnOk.Location = New-Object Drawing.Point(714, 578)
        $btnOk.Anchor   = 'Bottom,Right'
        $btnOk.Add_Click({ $dlg.Close() })
        $dlg.Controls.Add($btnOk)
        $dlg.AcceptButton = $btnSave
        $dlg.CancelButton = $btnOk
        # Start with the cursor in the score box, so the long text is not shown as selected.
        $dlg.Add_Shown({ $txtScore.Select() })

        [void]$dlg.ShowDialog($script:ui.Form)
        $dlg.Dispose()
    }

    $ui.Scan = $onScan
    $ui.TiePick = $onTiePick
    $btnScan.Add_Click($onScan)
    $btnBrowse.Add_Click($onBrowse)
    $btnMove.Add_Click($onMove)
    $btnAll.Add_Click($onCheckAll)
    $btnNone.Add_Click($onCheckNone)
    $btnLog.Add_Click($onOpenLog)
    $btnDry.Add_Click($onDry)
    $btnCancel.Add_Click($onCancel)
    $btnSettings.Add_Click($onSettings)
    $btnClose.Add_Click($onClose)
    # Safe close: while background work runs, one click asks to stop the work and
    # keeps the window open (the close is cancelled). The work stops within about
    # a second, the poll timer then closes the window itself. A further click
    # while stopping just waits.
    # The window must never close with the worker still in the middle of a move,
    # because the log writer would never flush its last lines.
    $closeForm = {
        param($sender, $e)
        if ($script:bgHandle) {
            $script:closingAfterStop = $true
            Request-Cancel $script:bgHandle.Token
            $e.Cancel = $true
            try { $script:ui.LblStatus.Text = 'Stopping the work...' } catch {}
        }
    }
    $form.Add_FormClosing($closeForm)

    $form.AcceptButton = $btnScan

    [void]$form.ShowDialog()
    $form.Dispose()
}

# the packaged .exe has no console, so this can fail there
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}

# A packaged .exe (ps2exe -noConsole) has no console window at all
if (-not ('Win32.Con' -as [type])) {
    Add-Type -Namespace Win32 -Name Con -MemberDefinition '[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();'
}
$consoleWindow = [IntPtr]::Zero
try { $consoleWindow = [Win32.Con]::GetConsoleWindow() } catch {}

# True only when a real console is attached. Redirected output has no cursor and no keys.
$hasConsole = $false
try { $null = [Console]::KeyAvailable; $null = [Console]::SetCursorPosition(0, 0); $hasConsole = $true } catch { $hasConsole = $false }
$consoleWidth = 0
if ($hasConsole) { try { $consoleWidth = [Console]::WindowWidth } catch { $consoleWidth = 0 } }

# ---- window or text mode: the window needs a desktop and free input and output ----
$gui = $false
if ($env:MV_FORCE_GUI -eq '1') {
    $gui = $true
}
elseif ($env:MV_FORCE_CONSOLE -ne '1' -and [Environment]::UserInteractive) {
    if ($env:BATFILE -like '*.exe') {
        # the packaged .exe has no console, so the window is the only screen
        $gui = $true
    } else {
        try {
            if (-not [Console]::IsInputRedirected -and -not [Console]::IsOutputRedirected) { $gui = $true }
        } catch { $gui = $false }
    }
}
if ($gui) {
    Show-Gui
    return
}

# Plan 3.7: the text mode can run a dry run too: -DryRun, or the env value the
# user sets before the start, prints the plan and writes DRY lines, moving nothing.
$dryRun = ($env:MV_DRYRUN -eq '1')
try { if ($PSBoundParameters.ContainsKey('DryRun')) { $dryRun = [bool]$PSBoundParameters['DryRun'] } } catch {}

# the text mode needs the banner size before the first screen
Initialize-Banner

# ================= Step 1: choose which file names to read =================
Clear-Screen
Draw-Banner
if ($hasConsole) { [Console]::SetCursorPosition(0, $script:bannerRows) }
Write-Host "Which video names should be read?" -ForegroundColor Cyan
Write-Host "  [A] All languages - Arabic and others   (default, press Enter)"
Write-Host "  [R] Arabic names only"
Write-Host "  [E] English and other non-Arabic names"
Write-Host "`nPress a key: " -NoNewline
do { $k = Wait-Key } while ($k.Key -ne 'Enter' -and $k.Key -ne 'A' -and $k.Key -ne 'R' -and $k.Key -ne 'E')
$mode = 'A'
if ($k.Key -eq 'R') { $mode = 'R' } elseif ($k.Key -eq 'E') { $mode = 'E' }

# ================= Step 2: scan =================
$Path = $env:BATDIR
Load-Settings
$lastFolderTxt = Get-LastFolder
if ($lastFolderTxt -and (Test-Path -LiteralPath $lastFolderTxt -PathType Container)) { $Path = $lastFolderTxt }
# Plan 5.5: a sensitive folder needs an explicit Yes before the scan starts.
if (Test-SensitiveFolder $Path) {
    Write-Host "`nWarning: this folder is sensitive." -ForegroundColor Yellow
    Write-Host "  $Path" -ForegroundColor Yellow
    Write-Host "It is the Windows folder, a drive root, or the user folder." -ForegroundColor Yellow
    Write-Host "Scan it anyway? (Y/N): " -NoNewline
    $okSensitive = (Normalize-Input (Read-LineAnim)).Trim().ToUpper()
    if ($okSensitive -ne 'Y') { Write-Host "`nCancelled."; exit 0 }
}
$scan = Get-ScanResult $Path $mode
Set-LastFolder $scan.Path
try { Save-Settings } catch {}
$Path      = $scan.Path
$modeName  = $scan.ModeName
$plan      = @($scan.Plan)
$noMatch   = @($scan.NoMatch)
$skipped   = $scan.Skipped
$subWillMove = $scan.SubWillMove
$subUnmatched = @($scan.SubUnmatched)

# ================= Step 3: screen =================
function Show-Plan([int]$pg) {
    Clear-Screen
    Draw-Banner
    if ($hasConsole) { [Console]::SetCursorPosition(0, $script:bannerRows) }
    Write-Host "Filter: $modeName   |   Videos read: $($scan.Videos)   |   Skipped by filter: $skipped" -ForegroundColor Cyan
    foreach ($n in ($noMatch | Select-Object -First 3)) { Write-Host ("No matching folder: " + (Cut $n 70)) -ForegroundColor DarkGray }
    if ($noMatch.Count -gt 3) { Write-Host "... and $($noMatch.Count - 3) more without a folder" -ForegroundColor DarkGray }
    Write-Host "Subtitle files found: $($scan.SubFiles)   |   will move: $subWillMove   |   not matched: $($subUnmatched.Count)" -ForegroundColor Cyan
    foreach ($n in ($subUnmatched | Select-Object -First 3)) { Write-Host ("No video/folder for subtitle: " + (Cut $n.Name 60)) -ForegroundColor DarkGray }
    if ($plan.Count -eq 0) { return }
    $pages = [int][math]::Ceiling($plan.Count / $perPage)
    Write-Host "`nMatches found (page $($pg + 1) of $pages)   [+N = subtitle / same-name files moving with the video]:" -ForegroundColor Cyan
    $start = $pg * $perPage
    $end   = [math]::Min($start + $perPage, $plan.Count) - 1
    for ($i = $start; $i -le $end; $i++) {
        $p = $plan[$i]
        $x = ''; if ($p.IsSub) { $x = ' [sub only]' } elseif ($p.Extra.Count -gt 0) { $x = " +$($p.Extra.Count)" }
        $scoreTag = "[$($p.Score)%]"
        $folderName = $p.Folder.Name
        if ($p.IsNew) { $scoreTag = '[new]'; $folderName = $p.Folder.Name + ' (new folder)' }
        elseif ($p.Tie) {
            $scoreTag = '[tie]'
            $folderName = (@($p.TieFolders) | ForEach-Object { $_.Name }) -join '  /  '
        }
        Write-Host ("{0,3}. {1} {2}  ->  {3}{4}" -f ($i + 1), $scoreTag, (Cut $p.Video.Name 36), (Cut $folderName 36), $x) -ForegroundColor Yellow
    }
}

# Plan 2.2: a tied video is never moved silently. The user picks one of its folders,
# or leaves it (Q). Returns the chosen folder, or $null when the item stays.
function Choose-TieFolder($item) {
    Write-Host "`nTie for '$($item.Video.Name)': two folders score the same." -ForegroundColor Yellow
    $n = 0
    foreach ($f in $item.TieFolders) {
        $n++
        Write-Host ("  [{0}] {1}" -f $n, $f.Name)
    }
    Write-Host "  [Q] leave it here"
    Write-Host "Pick 1-$($item.TieFolders.Count) or Q: " -NoNewline
    $ans = (Normalize-Input (Read-LineAnim)).Trim().ToUpper()
    if ($ans -match '^[1-9]$') {
        $idx = [int]$ans - 1
        if ($idx -lt $item.TieFolders.Count) { return $item.TieFolders[$idx] }
    }
    return $null
}

# ================= Step 4: choose what to move =================
$toMove = @()
if ($plan.Count -eq 0) {
    Show-Plan 0
    Write-Host "`nNothing to move." -ForegroundColor Yellow
}
elseif ($plan.Count -eq 1) {
    Show-Plan 0
    if ($plan[0].Tie) {
        $picked = Choose-TieFolder $plan[0]
        if ($picked) { $plan[0].Folder = $picked; $toMove = @($plan[0]) }
    } else {
        Write-Host "`nMove it? (Y/N): " -NoNewline
        do { $k = Wait-Key } while ($k.Key -ne 'Y' -and $k.Key -ne 'N')
        Write-Host $k.Key
        if ($k.Key -eq 'Y') { $toMove = @($plan[0]) }
    }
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
        if ($in -eq 'A') {
            # Tied items still need a pick: ask for each one before anything moves.
            $toMove = @()
            foreach ($it in $plan) {
                if ($it.Tie) {
                    $picked = Choose-TieFolder $it
                    if ($picked) { $it.Folder = $picked; $toMove += $it }
                } else { $toMove += $it }
            }
            $done = $true
        }
        elseif ($in -eq 'Q' -or $in -eq 'N') { $done = $true }
        elseif ($in -eq 'F' -and $pages -gt 1) { $page = ($page + 1) % $pages }
        elseif ($in -eq 'B' -and $pages -gt 1) { $page = ($page - 1 + $pages) % $pages }
        else {
            $sel = Parse-Selection $in $plan.Count
            if ($null -eq $sel) { $msg = "Invalid input. Use numbers from 1 to $($plan.Count), like 1,3 or 2-4." }
            else {
                $toMove = @()
                foreach ($idx in $sel) {
                    $it = $plan[$idx - 1]
                    if ($it.Tie) {
                        $picked = Choose-TieFolder $it
                        if ($picked) { $it.Folder = $picked; $toMove += $it }
                    } else { $toMove += $it }
                }
                $done = $true
            }
        }
    }
}

# ================= Step 5: move =================
if ($toMove.Count -gt 0) {
    Write-Host ""
    if ($dryRun) {
        $res = Invoke-Move $toMove $Path -DryRun
        Write-Host "Dry run: nothing moved. Planned videos: $($res.Ok)   Planned subtitle/extra files: $($res.ExtraOk)" -ForegroundColor Green
        if ($res.LogPath) { Write-Host "Plan log (DRY lines): $($res.LogPath)" -ForegroundColor DarkGray }
    } else {
        $res = Invoke-Move $toMove $Path
        foreach ($err in $res.Errors) {
            if ($err.IsExtra) { Write-Host "Failed (extra file): $($err.File) - $($err.Message)" -ForegroundColor Red }
            else {
                Write-Host "Failed: $($err.File) - $($err.Message)" -ForegroundColor Red
                if ($err.ExtraCount -gt 0) { Write-Host "  Its $($err.ExtraCount) subtitle/extra file(s) stayed beside it." -ForegroundColor DarkGray }
            }
        }
        $errTotal = $res.Errors.Count
        if ($errTotal -gt 0) { Write-Host "Errors total: $errTotal (the full list is in the log)" -ForegroundColor Red }
        Write-Host "`nDone. Videos moved: $($res.Ok)  Failed: $($res.Fail)   |   Subtitle/extra files moved: $($res.ExtraOk)  Failed: $($res.ExtraFail)" -ForegroundColor Green
        if ($res.LogPath) { Write-Host "Log file (use it to undo): $($res.LogPath)" -ForegroundColor DarkGray }
    }
}
elseif ($plan.Count -gt 0) {
    Write-Host "`nCancelled."
}

Write-Host "`nPress any key to close..." -ForegroundColor DarkGray
[void](Wait-Key)


} catch {
    $errText = $_.Exception.Message
    if ($consoleWindow -eq [IntPtr]::Zero) {
        # window-only build: tell the user with a box, there is no console to print to
        try {
            Add-Type -AssemblyName System.Windows.Forms
            [Windows.Forms.MessageBox]::Show($errText, 'Move Videos - Error', 'OK', 'Error') | Out-Null
        } catch {}
    } else {
        Write-Host "`nError: $errText" -ForegroundColor Red
        try { Read-Host "Press Enter to close" } catch {}
    }
}
