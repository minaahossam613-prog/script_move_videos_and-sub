# Permanent real-tie window test, cancel path.
# Scan a real tie, press Move checked, close the tie picker with no pick,
# and check that nothing moves and no log is written.
$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot
$scriptPath = Join-Path $root 'move_videos.ps1'
$base = Join-Path ([IO.Path]::GetTempPath()) ('tie_gui_cancel_' + (Get-Date -Format 'yyyyMMdd_HHmmss_fff'))
$d = Join-Path $base 'case'
New-Item -ItemType Directory -Path $d -Force | Out-Null
Copy-Item -LiteralPath $scriptPath -Destination $d

[IO.File]::WriteAllText((Join-Path $d 'Best Movies 2024.mp4'), 'x')
New-Item -ItemType Directory -Path (Join-Path $d 'Best Movies') -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $d 'Movies Best') -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $d 'Best Movies 2024.en.srt'), 'x')

Add-Type @"
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class TieWin {
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc f, IntPtr l);
    [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr p, EnumProc f, IntPtr l);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
    public static IntPtr Top(uint target, string title) {
        IntPtr found = IntPtr.Zero;
        EnumWindows(delegate(IntPtr h, IntPtr l) {
            uint pid; GetWindowThreadProcessId(h, out pid);
            var t = new StringBuilder(256); GetWindowText(h, t, 256);
            if (pid == target && (title == "*" || t.ToString() == title)) { found = h; return false; }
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
            var t = new StringBuilder(4096); GetWindowText(h, t, 4096);
            if (t.ToString().IndexOf(part, StringComparison.OrdinalIgnoreCase) >= 0) { hit = true; return false; }
            return true;
        }, IntPtr.Zero);
        return hit;
    }
}
"@

function Wait-Top([uint32]$procId, [string]$title, [int]$tries = 30) {
    $h = [IntPtr]::Zero
    for ($i = 0; $i -lt $tries -and $h -eq [IntPtr]::Zero; $i++) {
        Start-Sleep -Milliseconds 300
        $h = [TieWin]::Top($procId, $title)
    }
    return $h
}

$p = $null
$h = [IntPtr]::Zero
try {
$p = Start-Process -FilePath 'powershell.exe' -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','move_videos.ps1','-Gui' -WorkingDirectory $d -PassThru
$h = [IntPtr]::Zero
for ($i = 0; $i -lt 60 -and $h -eq [IntPtr]::Zero; $i++) {
    Start-Sleep -Milliseconds 250
    if (-not $p.HasExited) { $p.Refresh(); if ($p.MainWindowTitle -eq 'Move Videos and Subtitles') { $h = $p.MainWindowHandle } }
}
Write-Host ("window handle: " + $h)
Write-Host ("window title: " + $p.MainWindowTitle)
if ($h -eq [IntPtr]::Zero) { throw 'main window did not open' }
Start-Sleep -Seconds 2
[void][TieWin]::SetWindowPos($h, [IntPtr]::Zero, 40, 40, 0, 0, 0x0001)
Start-Sleep -Milliseconds 500
[void][TieWin]::SetForegroundWindow($h)
Start-Sleep -Milliseconds 500

# Scan the tie case.
$btnScan = [TieWin]::Child($h, 'BUTTON', 'Scan')
Write-Host ("scan button: " + $btnScan)
[void][TieWin]::PostMessage($btnScan, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)
Start-Sleep -Seconds 3
Write-Host ("has '1 match(es) ready': " + ([TieWin]::HasText($h, '1 match(es) ready')))
Write-Host ("has 'tie': " + ([TieWin]::HasText($h, 'tie')))
if (-not [TieWin]::HasText($h, 'tie')) { throw 'no tie row shown' }

# Press Move checked: the picker must open.
$btnMove = [TieWin]::Child($h, 'BUTTON', 'Move checked')
[void][TieWin]::PostMessage($btnMove, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)
$dlg = Wait-Top ([uint32]$p.Id) 'Two folders match. Pick one.'
Write-Host ("tie picker dialog: " + $dlg)
if ($dlg -eq [IntPtr]::Zero) { throw 'tie picker did not open' }

try {
    Add-Type -AssemblyName System.Drawing
    $bmp = New-Object Drawing.Bitmap 1200, 750
    $gfx = [Drawing.Graphics]::FromImage($bmp)
    $gfx.CopyFromScreen(0, 0, 0, 0, $bmp.Size)
    $shot = Join-Path $base 'gui_cancel_picker.png'
    $bmp.Save($shot, [Drawing.Imaging.ImageFormat]::Png)
    Write-Host ("screenshot: " + $shot)
    $gfx.Dispose(); $bmp.Dispose()
} catch { Write-Host ("screenshot failed: " + $_.Exception.Message) }

# Close the picker with no pick. First try WM_CLOSE, then WM_SYSCOMMAND SC_CLOSE.
[void][TieWin]::SetForegroundWindow([IntPtr]$dlg)
Start-Sleep -Milliseconds 400
[void][TieWin]::PostMessage([IntPtr]$dlg, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)
Start-Sleep -Seconds 2
$still = [TieWin]::Top([uint32]$p.Id, 'Two folders match. Pick one.')
if ($still -ne [IntPtr]::Zero) {
    Write-Host ("picker still open after WM_CLOSE (" + $still + "), trying SC_CLOSE")
    [void][TieWin]::PostMessage([IntPtr]$still, 0x0112, [IntPtr]0xF060, [IntPtr]::Zero)
    Start-Sleep -Seconds 2
    $still = [TieWin]::Top([uint32]$p.Id, 'Two folders match. Pick one.')
}
Write-Host ("picker after close attempt: " + $still)
if ($still -ne [IntPtr]::Zero) { throw 'could not close the picker' }

# No confirm dialog may appear after a cancel.
Start-Sleep -Seconds 2
$confirm = Wait-Top ([uint32]$p.Id) '*' 6
Write-Host ("other top window after cancel: " + $confirm)

# Disk must be unchanged.
Write-Host '--- disk after cancel ---'
$rootVideo = Test-Path -LiteralPath (Join-Path $d 'Best Movies 2024.mp4')
$inBest = Test-Path -LiteralPath (Join-Path $d 'Best Movies\Best Movies 2024.mp4')
$inMovies = Test-Path -LiteralPath (Join-Path $d 'Movies Best\Best Movies 2024.mp4')
$rootSrt = Test-Path -LiteralPath (Join-Path $d 'Best Movies 2024.en.srt')
$srtBest = Test-Path -LiteralPath (Join-Path $d 'Best Movies\Best Movies 2024.en.srt')
$srtMovies = Test-Path -LiteralPath (Join-Path $d 'Movies Best\Best Movies 2024.en.srt')
$logs = @(Get-ChildItem -LiteralPath $d -Filter 'move_log_*.txt' -File -Recurse)
Write-Host ("root video: " + $rootVideo)
Write-Host ("video in Best Movies: " + $inBest)
Write-Host ("video in Movies Best: " + $inMovies)
Write-Host ("root srt: " + $rootSrt)
Write-Host ("srt in Best Movies: " + $srtBest)
Write-Host ("srt in Movies Best: " + $srtMovies)
Write-Host ("logs: " + $logs.Count)

$pass = $rootVideo -and $rootSrt -and -not $inBest -and -not $inMovies -and -not $srtBest -and -not $srtMovies -and ($logs.Count -eq 0)
Write-Host ("RESULT: " + $(if ($pass) { 'PASS - cancel stopped the move, nothing moved' } else { 'FAIL - a file moved or a log was written' }))

} catch {
    Write-Host ("ERROR: " + $_.Exception.Message)
    throw
} finally {
    # Always close the window, even after an error, so no app process stays open.
    if ($p -and -not $p.HasExited) {
        if ($h -ne [IntPtr]::Zero) {
            try { [void][TieWin]::PostMessage($h, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero) } catch {}
        }
        $closed = $false
        try { $closed = $p.WaitForExit(15000) } catch {}
        if (-not $closed) {
            if ($h -ne [IntPtr]::Zero) {
                try { [void][TieWin]::PostMessage($h, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero) } catch {}
            }
            try { $closed = $p.WaitForExit(8000) } catch {}
        }
        if ($closed) { Write-Host ("window closed in finally (exit: " + $p.ExitCode + ")") }
        else { Write-Host 'window still open after WM_CLOSE, stopping the process' }
        if (-not $p.HasExited) {
            try { $p.Kill(); $p.WaitForExit(5000) | Out-Null } catch {}
            Write-Host 'process stopped in finally'
        }
    }
}
Write-Host ("CASE_DIR=" + $d)
Write-Host ("BASE_DIR=" + $base)
if (-not ($pass -eq $true)) { throw 'cancel path failed' }
