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
