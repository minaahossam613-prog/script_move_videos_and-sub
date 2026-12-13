# End-to-end tests for move_videos.ps1, move_videos_part9.bat and README.md
# Run:  powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-MoveVideos.ps1
# Each test builds a small folder in %TEMP%, runs the real script, and checks the files on disk.
# The temp folder is deleted at the end.

$ErrorActionPreference = 'Stop'

$root    = Split-Path -Parent $PSScriptRoot
$ps1Path = Join-Path $root 'move_videos.ps1'
$batPath = Join-Path $root 'move_videos_part9.bat'
$mdPath  = Join-Path $root 'README.md'

$base  = Join-Path ([IO.Path]::GetTempPath()) ('mvtests_' + (Get-Date -Format 'yyyyMMdd_HHmmss_fff'))
$ioDir = Join-Path $base '_io'
New-Item -ItemType Directory -Path $ioDir -Force | Out-Null
$caseNo = 0
$ioNo   = 0

$script:pass = 0
$script:fail = 0

function Check([string]$name, [bool]$ok, [string]$detail = '') {
    if ($ok) {
        $script:pass++
        Write-Host ("  PASS  " + $name) -ForegroundColor Green
    } else {
        $script:fail++
        Write-Host ("  FAIL  " + $name) -ForegroundColor Red
        if ($detail) { Write-Host ("        " + $detail) -ForegroundColor DarkGray }
    }
}

function New-Case([string]$name, [switch]$Bat) {
    $script:caseNo++
    $dir = Join-Path $base ('{0:D2} {1}' -f $script:caseNo, $name)
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    if ($Bat) { Copy-Item -LiteralPath $batPath -Destination $dir }
    else      { Copy-Item -LiteralPath $ps1Path -Destination $dir }
    $dir
}

function New-File([string]$dir, [string]$name) {
    $p = Join-Path $dir $name
    $parent = Split-Path -Parent $p
    if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
    Set-Content -LiteralPath $p -Value 'x' -Encoding ASCII
    $p
}

# Runs the program in $Dir with $InputText on stdin. Returns exit code and all screen text.
# Input goes through a pipe ("type file | program"): Read-Host reads one line at a time from a pipe.
function Invoke-Case([string]$Dir, [string]$InputText, [switch]$Bat, [string]$WorkDir) {
    $script:ioNo++
    $in  = Join-Path $ioDir ("in$script:ioNo.txt")
    $out = Join-Path $ioDir ("out$script:ioNo.txt")
    $run = Join-Path $ioDir ("run$script:ioNo.cmd")
    Set-Content -LiteralPath $in -Value $InputText -Encoding ASCII -NoNewline
    if (-not $WorkDir) { $WorkDir = $Dir }
    if ($Bat) {
        $line = 'type "' + $in + '" | cmd /c "' + (Join-Path $Dir 'move_videos_part9.bat') + '" > "' + $out + '" 2>&1'
    } else {
        $line = 'type "' + $in + '" | powershell.exe -NoProfile -ExecutionPolicy Bypass -File "' +
                (Join-Path $Dir 'move_videos.ps1') + '" > "' + $out + '" 2>&1'
    }
    $exitLine = 'echo EXIT=%errorlevel% >> "' + $out + '"'
    Set-Content -LiteralPath $run -Value @('@echo off', $line, $exitLine) -Encoding ASCII
    $p = Start-Process -FilePath 'cmd.exe' -ArgumentList '/c', ('"' + $run + '"') -WorkingDirectory $WorkDir -NoNewWindow -PassThru
    $finished = $p.WaitForExit(180000)
    if (-not $finished) { try { $p.Kill() } catch {} }
    $text = [string](Get-Content -LiteralPath $out -Raw -Encoding Default)
    $exit = -1
    $m = [regex]::Match($text, 'EXIT=(-?\d+)')
    if ($m.Success) { $exit = [int]$m.Groups[1].Value; $text = $text.Substring(0, $m.Index) }
    if (-not $finished) { $text += "`nTIMEOUT" }
    [pscustomobject]@{ Exit = $exit; Text = $text }
}

function Get-LogFile([string]$Dir) {
    @(Get-ChildItem -LiteralPath $Dir -Filter 'move_log_*.txt' -File)
}

function Get-LineInfo([string]$Path) {
    $b = [IO.File]::ReadAllBytes($Path)
    $crlf = 0; $lone = 0
    for ($i = 0; $i -lt $b.Length; $i++) {
        if ($b[$i] -eq 10) { if ($i -gt 0 -and $b[$i-1] -eq 13) { $crlf++ } else { $lone++ } }
    }
    [pscustomobject]@{
        CRLF = $crlf
        LoneLF = $lone
        BOM = ($b.Length -ge 3 -and $b[0] -eq 239 -and $b[1] -eq 187 -and $b[2] -eq 191)
    }
}

Write-Host ''
Write-Host 'move_videos tests' -ForegroundColor Cyan
Write-Host ("temp: " + $base) -ForegroundColor DarkGray

# ---------------------------------------------------------------- 1. path with spaces and an apostrophe
Write-Host '1. folder path with spaces and an apostrophe' -ForegroundColor Cyan
$d = New-Case "it's a test folder"
New-File $d 'Best Movies 2024.mp4' | Out-Null
New-Item -ItemType Directory -Path (Join-Path $d 'Best Movies') | Out-Null
New-File $d 'Best Movies 2024.en.srt' | Out-Null
New-File $d 'Best Movies 2024.jpg' | Out-Null
$r = Invoke-Case $d "`nY`n`n`n"
Check 'exit code 0' ($r.Exit -eq 0) ("exit " + $r.Exit + ' :: ' + $r.Text)
Check 'no "handle is invalid" error' (-not ($r.Text -match 'handle is invalid')) $r.Text
Check 'match score is 83% (average of both sides)' ($r.Text -match '\[83%\]') $r.Text
Check 'video moved into the folder' (Test-Path -LiteralPath (Join-Path $d 'Best Movies\Best Movies 2024.mp4'))
Check 'subtitle moved with the video' (Test-Path -LiteralPath (Join-Path $d 'Best Movies\Best Movies 2024.en.srt'))
Check 'image stayed in the main folder' (Test-Path -LiteralPath (Join-Path $d 'Best Movies 2024.jpg'))
Check 'script itself was not moved' (Test-Path -LiteralPath (Join-Path $d 'move_videos.ps1'))
Check 'screen shows 1 video moved' ($r.Text -match 'Videos moved: 1') $r.Text
$logs = Get-LogFile $d
Check 'log file written' ($logs.Count -eq 1)
$movedLines = 0
if ($logs.Count -eq 1) { $movedLines = @(Get-Content -LiteralPath $logs[0].FullName | Where-Object { $_ -like 'MOVED*' }).Count }
Check 'log has 2 MOVED lines (video + subtitle)' ($movedLines -eq 2) ("lines: " + $movedLines)

# ---------------------------------------------------------------- 2. started from another working directory
Write-Host '2. started from another working directory' -ForegroundColor Cyan
$d = New-Case 'other working directory'
New-File $d 'Alpha Clip.mp4' | Out-Null
New-Item -ItemType Directory -Path (Join-Path $d 'Alpha Clip') | Out-Null
$r = Invoke-Case $d "`nY`n`n`n" -WorkDir $base
Check 'exit code 0' ($r.Exit -eq 0) ("exit " + $r.Exit + ' :: ' + $r.Text)
Check 'used the script folder, not the working folder' (Test-Path -LiteralPath (Join-Path $d 'Alpha Clip\Alpha Clip.mp4'))
Check 'nothing created in the working folder' (-not (Test-Path -LiteralPath (Join-Path $base 'Alpha Clip')))

# ---------------------------------------------------------------- 3. .bat file, path with space and apostrophe
Write-Host '3. .bat file in a path with space and apostrophe' -ForegroundColor Cyan
$d = New-Case "bat it's a test folder" -Bat
New-File $d 'Best Movies 2024.mp4' | Out-Null
New-Item -ItemType Directory -Path (Join-Path $d 'Best Movies') | Out-Null
New-File $d 'Best Movies 2024.en.srt' | Out-Null
$r = Invoke-Case $d "`nY`n`n`n" -Bat
Check 'exit code 0' ($r.Exit -eq 0) ("exit " + $r.Exit + ' :: ' + $r.Text)
Check 'no "handle is invalid" error' (-not ($r.Text -match 'handle is invalid')) $r.Text
Check 'video moved' (Test-Path -LiteralPath (Join-Path $d 'Best Movies\Best Movies 2024.mp4'))
Check 'subtitle moved' (Test-Path -LiteralPath (Join-Path $d 'Best Movies\Best Movies 2024.en.srt'))
Check 'log file written' ((Get-LogFile $d).Count -eq 1)

# ---------------------------------------------------------------- 4. score = average of precision and coverage
Write-Host '4. match score is the average of both sides' -ForegroundColor Cyan
$d = New-Case 'score average'
New-File $d 'Best Movies 2024.mp4' | Out-Null
New-Item -ItemType Directory -Path (Join-Path $d 'Best Movies') | Out-Null
New-Item -ItemType Directory -Path (Join-Path $d 'Best Movies 2024 Extra Clip More Words') | Out-Null
$r = Invoke-Case $d "`nY`n`n`n"
Check 'short folder offered at 83%' ($r.Text -match '\[83%\]') $r.Text
Check 'long folder not offered' (-not ($r.Text -match 'Extra Clip')) $r.Text
Check 'video moved into the short folder' (Test-Path -LiteralPath (Join-Path $d 'Best Movies\Best Movies 2024.mp4'))
Check 'long folder stayed empty' (-not (Test-Path -LiteralPath (Join-Path $d 'Best Movies 2024 Extra Clip More Words\Best Movies 2024.mp4')))

$d = New-Case 'score below threshold'
New-File $d 'Best Movies 2024.mp4' | Out-Null
New-Item -ItemType Directory -Path (Join-Path $d 'Best Movies 2024 Extra Clip More Words') | Out-Null
$r = Invoke-Case $d "`n`n`n"
Check 'folder at 71% is rejected' ($r.Text -match 'No matching folder') $r.Text
Check 'nothing moved below the threshold' (Test-Path -LiteralPath (Join-Path $d 'Best Movies 2024.mp4'))

# ---------------------------------------------------------------- 5. a subtitle never moves without its video
Write-Host '5. subtitle stays when its video stays' -ForegroundColor Cyan
$d = New-Case 'orphan subtitles'
New-File $d 'Alpha.mp4' | Out-Null
New-File $d 'Alpha.en.srt' | Out-Null
New-File $d 'Beta.srt' | Out-Null
$r = Invoke-Case $d "`n`n`n"
Check 'shows "Nothing to move"' ($r.Text -match 'Nothing to move') $r.Text
Check 'subtitle of the unmoved video stayed' (Test-Path -LiteralPath (Join-Path $d 'Alpha.en.srt'))
Check 'subtitle with no video anywhere stayed' (Test-Path -LiteralPath (Join-Path $d 'Beta.srt'))
Check 'no log file written (no move)' ((Get-LogFile $d).Count -eq 0)

# ---------------------------------------------------------------- 6. subtitle joins a video already in a folder
Write-Host '6. subtitle moves alone only to a folder that holds its video' -ForegroundColor Cyan
$d = New-Case 'subtitle joins its video'
New-Item -ItemType Directory -Path (Join-Path $d 'Best Movies') | Out-Null
New-File $d 'Best Movies\Best Movies 2024.mp4' | Out-Null
New-File $d 'Best Movies 2024.en.srt' | Out-Null
$r = Invoke-Case $d "`nY`n`n`n"
Check 'exit code 0' ($r.Exit -eq 0) ("exit " + $r.Exit + ' :: ' + $r.Text)
Check 'shows [sub only]' ($r.Text -match '\[sub only\]') $r.Text
Check 'subtitle moved into the folder' (Test-Path -LiteralPath (Join-Path $d 'Best Movies\Best Movies 2024.en.srt'))
$logs = Get-LogFile $d
$moved = 0
if ($logs.Count -eq 1) { $moved = @(Get-Content -LiteralPath $logs[0].FullName | Where-Object { $_ -like 'MOVED*' }).Count }
Check 'log has 1 MOVED line' ($moved -eq 1) ("lines: " + $moved)

# ---------------------------------------------------------------- 7. .ts is not a video by default
Write-Host '7. .ts is not in the default video extensions' -ForegroundColor Cyan
$d = New-Case 'ts extension'
New-File $d 'Clip.ts' | Out-Null
New-Item -ItemType Directory -Path (Join-Path $d 'Clip') | Out-Null
$r = Invoke-Case $d "`n`n`n"
Check 'shows "Nothing to move"' ($r.Text -match 'Nothing to move') $r.Text
Check '.ts file stayed' (Test-Path -LiteralPath (Join-Path $d 'Clip.ts'))
$psText = [IO.File]::ReadAllText($ps1Path)
Check 'script default list has no .ts' (-not ($psText -match "(?m)^\`$exts[^\r\n]*'\.ts'")) 'the $exts line still lists .ts'
Check 'threshold in the script is 0.75' ($psText -match '(?m)^\$Threshold = 0\.75') 'threshold line not found'

# ---------------------------------------------------------------- 8. duplicate name in the target folder
Write-Host '8. duplicate name is reported and logged as FAILED' -ForegroundColor Cyan
$d = New-Case 'duplicate name'
New-File $d 'Best Movies 2024.mp4' | Out-Null
New-Item -ItemType Directory -Path (Join-Path $d 'Best Movies') | Out-Null
New-File $d 'Best Movies\Best Movies 2024.mp4' | Out-Null
$r = Invoke-Case $d "`nY`n`n`n"
Check 'exit code 0' ($r.Exit -eq 0) ("exit " + $r.Exit + ' :: ' + $r.Text)
Check 'says the file already exists' ($r.Text -match 'already exists') $r.Text
Check 'shows the failure' ($r.Text -match 'Failed: Best Movies 2024\.mp4') $r.Text
Check 'video stayed in the main folder' (Test-Path -LiteralPath (Join-Path $d 'Best Movies 2024.mp4'))
$logs = Get-LogFile $d
$failed = 0
if ($logs.Count -eq 1) { $failed = @(Get-Content -LiteralPath $logs[0].FullName | Where-Object { $_ -like 'FAILED*' }).Count }
Check 'log has 1 FAILED line' ($failed -eq 1) ("lines: " + $failed)

# ---------------------------------------------------------------- 9. language filter (E and R)
Write-Host '9. language filter (E = no Arabic letters, R = Arabic only)' -ForegroundColor Cyan
$ar = -join @(0x0641, 0x064A, 0x0644, 0x0645 | ForEach-Object { [char]$_ })   # a plain Arabic word
$d = New-Case 'filter E'
New-File $d ($ar + '.mp4') | Out-Null
New-Item -ItemType Directory -Path (Join-Path $d $ar) | Out-Null
New-File $d 'English Movie.mp4' | Out-Null
New-Item -ItemType Directory -Path (Join-Path $d 'English Movie') | Out-Null
$r = Invoke-Case $d "E`nY`n`n`n"
Check 'exit code 0' ($r.Exit -eq 0) ("exit " + $r.Exit + ' :: ' + $r.Text)
Check 'Arabic name skipped (1)' ($r.Text -match 'Skipped by filter: 1') $r.Text
Check 'non-Arabic video moved' (Test-Path -LiteralPath (Join-Path $d 'English Movie\English Movie.mp4'))
Check 'Arabic video stayed' (Test-Path -LiteralPath (Join-Path $d ($ar + '.mp4')))

$d = New-Case 'filter R'
New-File $d ($ar + '.mp4') | Out-Null
New-Item -ItemType Directory -Path (Join-Path $d $ar) | Out-Null
New-File $d 'English Movie.mp4' | Out-Null
New-Item -ItemType Directory -Path (Join-Path $d 'English Movie') | Out-Null
$r = Invoke-Case $d "R`nY`n`n`n"
Check 'Arabic video moved' (Test-Path -LiteralPath (Join-Path $d ($ar + '\' + $ar + '.mp4')))
Check 'non-Arabic video stayed' (Test-Path -LiteralPath (Join-Path $d 'English Movie.mp4'))
Check 'non-Arabic name skipped (1)' ($r.Text -match 'Skipped by filter: 1') $r.Text

# ---------------------------------------------------------------- 10. both files carry the same code, encodings, README
Write-Host '10. same code in both files, encodings and README' -ForegroundColor Cyan
$psText  = [IO.File]::ReadAllText($ps1Path)
$batText = [IO.File]::ReadAllText($batPath)
$marker  = "`$ErrorActionPreference = 'Stop'"
$pi = $psText.IndexOf($marker)
$bi = $batText.LastIndexOf('#PS_START#')   # the last one is the separator, not the mention in the command line
Check 'both files have the shared body' (($pi -ge 0) -and ($bi -ge 0)) ("ps1 index $pi, bat index $bi")
if (($pi -ge 0) -and ($bi -ge 0)) {
    $psBody  = $psText.Substring($pi).Replace("`r`n", "`n").Trim()
    $batBody = $batText.Substring($bi + '#PS_START#'.Length).Replace("`r`n", "`n").Trim()
    Check 'body of .ps1 equals the PowerShell part of .bat' ($psBody -eq $batBody) 'the two bodies differ'
}
Check 'bat sets BATDIR, BATFILE and SELFFILE' (($batText -match 'set "BATDIR=%~dp0"') -and ($batText -match 'set "BATFILE=%~f0"') -and ($batText -match 'set "SELFFILE=%~f0"'))
$bi2 = Get-LineInfo $ps1Path
$bi3 = Get-LineInfo $batPath
Check '.ps1 has a UTF-8 BOM' $bi2.BOM
Check '.bat has no BOM' (-not $bi3.BOM)
Check '.ps1 uses CRLF only' (($bi2.LoneLF -eq 0) -and ($bi2.CRLF -gt 0)) ("lone LF: " + $bi2.LoneLF)
Check '.bat uses CRLF only' (($bi3.LoneLF -eq 0) -and ($bi3.CRLF -gt 0)) ("lone LF: " + $bi3.LoneLF)
$mdText = [IO.File]::ReadAllText($mdPath)
Check 'README warns that files are moved' ($mdText -match 'Warning: this program MOVES your files')
Check 'README lists the changes' ($mdText -match 'Changes in this version')

# ---------------------------------------------------------------- 11. window mode
Write-Host '11. window mode (opens, scans, moves the ticked files, closes)' -ForegroundColor Cyan
if (-not [Environment]::UserInteractive) {
    Write-Host '  SKIP  no desktop session' -ForegroundColor DarkGray
} else {
    Add-Type @"
using System;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class MvWin {
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc f, IntPtr l);
    [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr p, EnumProc f, IntPtr l);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
    public static IntPtr Dialog(uint target) {
        IntPtr found = IntPtr.Zero;
        EnumWindows(delegate(IntPtr h, IntPtr l) {
            uint pid; GetWindowThreadProcessId(h, out pid);
            var c = new StringBuilder(256); GetClassName(h, c, 256);
            if (pid == target && c.ToString() == "#32770") { found = h; return false; }
            return true;
        }, IntPtr.Zero);
        return found;
    }
    public static IntPtr Child(IntPtr parent, string clsPart, string text) {
        IntPtr found = IntPtr.Zero;
        EnumChildWindows(parent, delegate(IntPtr h, IntPtr l) {
            var c = new StringBuilder(256); GetClassName(h, c, 256);
            var t = new StringBuilder(1024); GetWindowText(h, t, 1024);
            if (c.ToString().IndexOf(clsPart, StringComparison.OrdinalIgnoreCase) >= 0 && (text == "*" || t.ToString() == text)) { found = h; return false; }
            return true;
        }, IntPtr.Zero);
        return found;
    }
    public static bool HasText(IntPtr parent, string part) {
        bool hit = false;
        EnumChildWindows(parent, delegate(IntPtr h, IntPtr l) {
            var t = new StringBuilder(2048); GetWindowText(h, t, 2048);
            if (t.ToString().IndexOf(part, StringComparison.OrdinalIgnoreCase) >= 0) { hit = true; return false; }
            return true;
        }, IntPtr.Zero);
        return hit;
    }
}
"@
    $d = New-Case 'window mode'
    New-File $d 'Best Movies 2024.mp4' | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $d 'Best Movies') | Out-Null
    New-File $d 'Best Movies 2024.en.srt' | Out-Null
    $p = Start-Process -FilePath 'powershell.exe' -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','move_videos.ps1','-Gui' -WorkingDirectory $d -PassThru
    $h = [IntPtr]::Zero
    for ($i = 0; $i -lt 60 -and $h -eq [IntPtr]::Zero; $i++) {
        Start-Sleep -Milliseconds 250
        if (-not $p.HasExited) { $p.Refresh(); if ($p.MainWindowTitle -eq 'Move Videos and Subtitles') { $h = $p.MainWindowHandle } }
    }
    Check 'window opens with the program name' ($h -ne [IntPtr]::Zero) 'no window after 15 seconds'
    if ($h -ne [IntPtr]::Zero) {
        $btnScan = [MvWin]::Child($h, 'BUTTON', 'Scan')
        Check 'window has the Scan button' ($btnScan -ne [IntPtr]::Zero)
        [void][MvWin]::PostMessage($btnScan, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)   # BM_CLICK
        Start-Sleep -Seconds 3
        Check 'window lists the video it found' ([MvWin]::HasText($h, 'Videos read: 1'))
        Check 'window has the match list' (-not ([MvWin]::Child($h, 'SysListView32', '*') -eq [IntPtr]::Zero))

        [void][MvWin]::PostMessage([MvWin]::Child($h, 'BUTTON', 'Move checked'), 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)
        Start-Sleep -Seconds 2
        $yes = [MvWin]::Child([MvWin]::Dialog([uint32]$p.Id), 'BUTTON', '&Yes')
        Check 'window asks before it moves' ($yes -ne [IntPtr]::Zero)
        [void][MvWin]::PostMessage($yes, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)
        Start-Sleep -Seconds 3
        Check 'video moved from the window' (Test-Path -LiteralPath (Join-Path $d 'Best Movies\Best Movies 2024.mp4'))
        Check 'subtitle moved with the video' (Test-Path -LiteralPath (Join-Path $d 'Best Movies\Best Movies 2024.en.srt'))
        Check 'log file written from the window' ((Get-LogFile $d).Count -eq 1)

        for ($k = 0; $k -lt 10; $k++) {
            $box = [MvWin]::Dialog([uint32]$p.Id)
            if ($box -eq [IntPtr]::Zero) { break }
            $ok = [MvWin]::Child($box, 'BUTTON', 'OK')
            if ($ok -ne [IntPtr]::Zero) { [void][MvWin]::PostMessage($ok, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero) }
            Start-Sleep -Milliseconds 600
        }
        [void][MvWin]::PostMessage($h, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)   # WM_CLOSE
        $closed = $p.WaitForExit(15000)
        if (-not $closed) {
            [void][MvWin]::PostMessage($h, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)
            $closed = $p.WaitForExit(8000)
        }
        Check 'window closes with exit code 0' ($closed -and ($p.ExitCode -eq 0)) ('closed: ' + $closed)
    }
    if (-not $p.HasExited) { try { $p.Kill(); $p.WaitForExit(5000) } catch {} }
    Start-Sleep -Milliseconds 500
}

# ---------------------------------------------------------------- result
Write-Host ''
$total = $script:pass + $script:fail
Write-Host ("Result: {0} passed, {1} failed, {2} checks" -f $script:pass, $script:fail, $total) -ForegroundColor (@('Yellow','Green')[[int]($script:fail -eq 0)])

Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue

if ($script:fail -gt 0) { exit 1 } else { exit 0 }
