# ---- path setup: the folder that holds the script or the exe ----
param(
    [switch]$Console,   # force the text mode (no window)
    [switch]$Gui        # force the window, also when input or output is redirected
)
# MyCommand.Path is empty inside a packaged .exe, so the exe folder is used there
$scriptPath = $MyInvocation.MyCommand.Path
# a relative start (".\move_videos.ps1") must still find the real folder
if ($scriptPath -and -not [IO.Path]::IsPathRooted($scriptPath)) {
    try { $scriptPath = [IO.Path]::GetFullPath($scriptPath) } catch { $scriptPath = $null }
}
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
# -Console and -Gui work through the environment, because the .bat can not pass parameters
$env:MV_FORCE_CONSOLE = ''
$env:MV_FORCE_GUI = ''
if ($Console) { $env:MV_FORCE_CONSOLE = '1' }
if ($Gui) { $env:MV_FORCE_GUI = '1' }
# The console window is sized only when one exists. A window-only .exe has none,
# and starting cmd.exe there would open a console and hang.
if (-not ('Win32.Con' -as [type])) {
    Add-Type -Namespace Win32 -Name Con -MemberDefinition '[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();'
}
try { if ([Win32.Con]::GetConsoleWindow() -ne [IntPtr]::Zero) { cmd /c "mode con cols=100 lines=45" | Out-Null } } catch {}
$ErrorActionPreference = 'Stop'
try {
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

# ================= Settings =================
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

function Test-Lang([string]$name, [string]$langMode) {
    if ($langMode -eq 'R') { return ($name -match '\p{IsArabic}') }
    # English: any name without Arabic letters (Cyrillic, Chinese and others also pass)
    if ($langMode -eq 'E') { return ($name -notmatch '\p{IsArabic}') }
    return $true
}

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

# Finds the files that belong to a video: same name (+ optional language tags) + any extension
function Get-Companions($video, $othersInfo) {
    $key = Get-Key $video.BaseName
    if (-not $key) { return @() }
    @($othersInfo | Where-Object {
        ($MoveAllSameName -or ($subExts -contains $_.File.Extension.ToLower())) -and ($_.Keys -contains $key)
    } | ForEach-Object { $_.File })
}

# ================= Step A: scan a folder and build the plan =================
# Returns one object for the screen mode and for the window, so both behave the same.
function Get-ScanResult([string]$scanPath, [string]$langMode) {
    $p = $scanPath
    if ($p -and $p.Length -gt 3) { $p = $p.TrimEnd('\') }
    if ($p) { $p = [IO.Path]::GetFullPath($p) }
    if (-not (Test-Path -LiteralPath $p -PathType Container)) { throw "Folder not found: '$p'" }

    $folders   = @(Get-ChildItem -LiteralPath $p -Directory)
    $folderTok = @{}
    foreach ($f in $folders) { $folderTok[$f.FullName] = @(Get-Tokens $f.Name) }

    $allVideos = @(Get-ChildItem -LiteralPath $p -File | Where-Object { $exts -contains $_.Extension.ToLower() })
    $videos    = @($allVideos | Where-Object { Test-Lang $_.BaseName $langMode })
    $others    = @(Get-ChildItem -LiteralPath $p -File | Where-Object { $exts -notcontains $_.Extension.ToLower() -and $_.FullName -ne $env:BATFILE })

    $othersInfo = @($others | ForEach-Object {
        [pscustomobject]@{ File = $_; Keys = @(Get-Stems $_.Name | ForEach-Object { Get-Key $_ } | Where-Object { $_ }) }
    })
    $skipped = $allVideos.Count - $videos.Count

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
            $plan += [pscustomobject]@{ Video = $v; Folder = $best; Score = [math]::Round($bestScore * 100); Extra = @(Get-Companions $v $othersInfo); IsSub = $false }
        } else {
            $noMatch += $v.Name
        }
    }

    # ---- Subtitles left behind in the main folder without their video (e.g. the video was moved in an earlier run) ----
    $moving = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($item in $plan) { foreach ($e in $item.Extra) { [void]$moving.Add($e.FullName) } }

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
            if (-not (Test-Lang ([IO.Path]::GetFileNameWithoutExtension($o.Name)) $langMode)) { continue }
            $dest = $null
            foreach ($stem in (Get-Stems $o.Name)) {
                $k = Get-Key $stem
                if ($k -and $inFolders.ContainsKey($k)) { $dest = $inFolders[$k]; break }
            }
            # No video anywhere: leave the subtitle alone. A subtitle never moves without its video.
            if (-not $dest) { continue }
            # The video is still in the main folder: leave the subtitle beside it.
            if ($dest.FullName.TrimEnd('\') -eq $p.TrimEnd('\')) { continue }
            $plan += [pscustomobject]@{ Video = $o; Folder = $dest; Score = 100; Extra = @(); IsSub = $true }
            [void]$moving.Add($o.FullName)
        }
    }

    # Subtitle report (shown on screen)
    $subFiles     = @($others | Where-Object { $subExts -contains $_.Extension.ToLower() })
    $subUnmatched = @($subFiles | Where-Object { -not $moving.Contains($_.FullName) })
    $subWillMove  = $subFiles.Count - $subUnmatched.Count

    $modeName = @{ A = 'All languages'; R = 'Arabic only'; E = 'Non-Arabic only' }[$langMode]
    [pscustomobject]@{
        Path         = $p
        Mode         = $langMode
        ModeName     = $modeName
        Plan         = @($plan)
        NoMatch      = @($noMatch)
        Videos       = $videos.Count
        Skipped      = $skipped
        Folders      = $folders.Count
        SubFiles     = $subFiles.Count
        SubUnmatched = @($subUnmatched)
        SubWillMove  = $subWillMove
    }
}

# ================= Step B: move (works with long paths, over 260 characters) =================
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

# ---- undo log: one line per moved or failed file, written next to the videos ----
$script:logPath = $null
function Start-Log([string]$logFolder) {
    $script:logPath = Join-Path $logFolder ('move_log_' + (Get-Date -Format 'yyyyMMdd_HHmmss') + '.txt')
    try { Add-Content -LiteralPath $script:logPath -Value ("Move log - " + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')) -Encoding UTF8 } catch {}
}
function Write-Log([string]$line) {
    if (-not $script:logPath) { return }
    try { Add-Content -LiteralPath $script:logPath -Value $line -Encoding UTF8 } catch {}
}

# Moves every item of the plan. Returns the counts and the log path.
function Invoke-Move($movePlan, [string]$movePath) {
    $ok = 0; $fail = 0; $extraOk = 0; $extraFail = 0
    $errors = New-Object System.Collections.ArrayList
    $script:logPath = $null
    if (@($movePlan).Count -gt 0) { Start-Log $movePath }
    foreach ($item in $movePlan) {
        try {
            Move-Long $item.Video $item.Folder
            Write-Log ("MOVED  " + $item.Video.FullName + "  ->  " + $item.Folder.FullName)
            if ($item.IsSub) { $extraOk++ } else { $ok++ }
        } catch {
            if ($item.IsSub) { $extraFail++ } else { $fail++ }
            $msg = $_.Exception.Message
            if ($_.Exception.InnerException) { $msg = $_.Exception.InnerException.Message }
            Write-Host "Failed: $($item.Video.Name) - $msg" -ForegroundColor Red
            [void]$errors.Add("$($item.Video.Name): $msg")
            Write-Log ("FAILED " + $item.Video.FullName + "  ->  " + $item.Folder.FullName + "  :  " + $msg)
            if ($item.Extra.Count -gt 0) { Write-Host "  Its $($item.Extra.Count) subtitle/extra file(s) stayed beside it." -ForegroundColor DarkGray }
            continue   # video not moved, so keep its subtitles beside it
        }
        foreach ($e in $item.Extra) {
            try {
                Move-Long $e $item.Folder
                Write-Log ("MOVED  " + $e.FullName + "  ->  " + $item.Folder.FullName)
                $extraOk++
            }
            catch {
                $extraFail++
                $msg = $_.Exception.Message
                if ($_.Exception.InnerException) { $msg = $_.Exception.InnerException.Message }
                Write-Host "Failed (extra file): $($e.Name) - $msg" -ForegroundColor Red
                [void]$errors.Add("$($e.Name): $msg")
                Write-Log ("FAILED " + $e.FullName + "  ->  " + $item.Folder.FullName + "  :  " + $msg)
            }
        }
    }
    [pscustomobject]@{ Ok = $ok; Fail = $fail; ExtraOk = $extraOk; ExtraFail = $extraFail; Errors = @($errors); LogPath = $script:logPath }
}

# ================= Window mode (WinForms, inside PowerShell) =================
function Show-Gui {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    [Windows.Forms.Application]::EnableVisualStyles()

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
    $form.Controls.Add($lv)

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

    $btnClose = New-Object Windows.Forms.Button
    $btnClose.Text     = 'Close'
    $btnClose.Location = New-Object Drawing.Point(868, 556)
    $btnClose.Size     = New-Object Drawing.Size(82, 32)
    $btnClose.Anchor   = 'Bottom,Right'
    $ui.BtnClose = $btnClose
    $form.Controls.Add($btnClose)

    # ---- actions ----
    $onScan = {
        $u = $script:ui
        $path = $u.TxtFolder.Text.Trim()
        if (-not $path) {
            [Windows.Forms.MessageBox]::Show('Choose a folder first.', 'Move Videos', 'OK', 'Warning') | Out-Null
            return
        }
        $mode = 'A'
        if ($u.RbArabic.Checked) { $mode = 'R' } elseif ($u.RbOther.Checked) { $mode = 'E' }
        $u.BtnScan.Enabled = $false
        $u.Lv.Items.Clear()
        $u.LblStatus.Text = 'Reading the folder...'
        [Windows.Forms.Application]::DoEvents()
        try {
            $scan = Get-ScanResult $path $mode
            $script:lastScan = $scan
            foreach ($item in $scan.Plan) {
                $extra = ''
                if ($item.IsSub) { $extra = 'sub only' } elseif ($item.Extra.Count -gt 0) { $extra = '+' + $item.Extra.Count }
                $row = New-Object Windows.Forms.ListViewItem([string]$item.Video.Name)
                [void]$row.SubItems.Add([string]$item.Folder.Name)
                [void]$row.SubItems.Add([string]$item.Score + '%')
                [void]$row.SubItems.Add($extra)
                $row.Tag = $item
                $row.Checked = $true
                [void]$u.Lv.Items.Add($row)
            }
            $u.LblInfo.Text = "Folder: $($scan.Path)`r`nVideos read: $($scan.Videos)   |   Skipped by filter: $($scan.Skipped)   |   Folders: $($scan.Folders)   |   Subtitle files: $($scan.SubFiles) (will move: $($scan.SubWillMove))"
            if ($scan.Plan.Count -eq 0) {
                $u.LblStatus.Text = 'Nothing to move.'
            } elseif ($scan.NoMatch.Count -gt 0) {
                $u.LblStatus.Text = "$($scan.Plan.Count) match(es) ready. $($scan.NoMatch.Count) video(s) have no matching folder. Clear the ticks you do not want, then press Move checked."
            } else {
                $u.LblStatus.Text = "$($scan.Plan.Count) match(es) ready. Clear the ticks you do not want, then press Move checked."
            }
        } catch {
            $u.LblInfo.Text = ''
            $u.LblStatus.Text = 'Could not read the folder.'
            [Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Move Videos', 'OK', 'Error') | Out-Null
        } finally {
            $u.BtnScan.Enabled = $true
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

    $onMove = {
        $u = $script:ui
        if (-not $script:lastScan) {
            [Windows.Forms.MessageBox]::Show('Press Scan first.', 'Move Videos', 'OK', 'Information') | Out-Null
            return
        }
        $chosen = @()
        foreach ($row in $u.Lv.Items) { if ($row.Checked) { $chosen += $row.Tag } }
        if ($chosen.Count -eq 0) {
            [Windows.Forms.MessageBox]::Show('No file is ticked.', 'Move Videos', 'OK', 'Information') | Out-Null
            return
        }
        $answer = [Windows.Forms.MessageBox]::Show(
            "Move $($chosen.Count) item(s)?`r`n`r`nThis MOVES the files. There is no automatic undo.`r`nUse the log file to move them back.",
            'Move Videos', 'YesNo', 'Warning')
        if ($answer -ne 'Yes') { return }
        $u.BtnMove.Enabled = $false
        $u.LblStatus.Text = 'Moving...'
        [Windows.Forms.Application]::DoEvents()
        try {
            $res = Invoke-Move $chosen $script:lastScan.Path
            $msg = "Videos moved: $($res.Ok)   Failed: $($res.Fail)`r`nSubtitle/extra files moved: $($res.ExtraOk)   Failed: $($res.ExtraFail)"
            if ($res.LogPath) {
                $msg += "`r`n`r`nLog file: $($res.LogPath)"
                $script:lastLog = $res.LogPath
                $u.BtnLog.Enabled = $true
            }
            if ($res.Errors.Count -gt 0) {
                $msg += "`r`n`r`nProblems:`r`n" + (($res.Errors | Select-Object -First 8) -join "`r`n")
            }
            [Windows.Forms.MessageBox]::Show($msg, 'Move Videos', 'OK', 'Information') | Out-Null
            & $script:ui.Scan
        } catch {
            [Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Move Videos', 'OK', 'Error') | Out-Null
        } finally {
            $u.BtnMove.Enabled = $true
        }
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
    $onClose = { $script:ui.Form.Close() }

    $ui.Scan = $onScan
    $btnScan.Add_Click($onScan)
    $btnBrowse.Add_Click($onBrowse)
    $btnMove.Add_Click($onMove)
    $btnAll.Add_Click($onCheckAll)
    $btnNone.Add_Click($onCheckNone)
    $btnLog.Add_Click($onOpenLog)
    $btnClose.Add_Click($onClose)
    $form.AcceptButton = $btnScan

    [void]$form.ShowDialog()
    $form.Dispose()
}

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

# ================= Step 2: scan =================
$Path = $env:BATDIR
$scan = Get-ScanResult $Path $mode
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
    if ($hasConsole) { [Console]::SetCursorPosition(0, $bannerRows) }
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

# ================= Step 5: move =================
if ($toMove.Count -gt 0) {
    Write-Host ""
    $res = Invoke-Move $toMove $Path
    Write-Host "`nDone. Videos moved: $($res.Ok)  Failed: $($res.Fail)   |   Subtitle/extra files moved: $($res.ExtraOk)  Failed: $($res.ExtraFail)" -ForegroundColor Green
    if ($res.LogPath) { Write-Host "Log file (use it to undo): $($res.LogPath)" -ForegroundColor DarkGray }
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
