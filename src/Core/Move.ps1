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
$script:logPath  = $null
$script:logWriter = $null
$script:logFallbackFolder = $null
$script:logStarted = $false

# Opens the log file. Tries the preferred folder (first new folder) then the fallback
# (scanned folder); the plain path first, then the long-path form (works inside the .exe).
function Open-Log([string]$folder) {
    $name = 'move_log_' + (Get-Date -Format 'yyyyMMdd_HHmmss') + '_' + $PID + '.txt'
    $utf8 = New-Object Text.UTF8Encoding($false)
    foreach ($path in @((Join-Path $folder $name), (Get-LongPath (Join-Path $folder $name)))) {
        try {
            $fs = [IO.FileStream]::new($path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::ReadWrite)
            $script:logWriter = [IO.StreamWriter]::new($fs, $utf8)
            $script:logPath = Join-Path $folder $name
            $script:logWriter.WriteLine('Move log - ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
            $script:logWriter.Flush()
            return $true
        } catch {}
    }
    return $false
}

function Start-Log([string]$fallbackFolder) {
    $script:logPath  = $null
    $script:logWriter = $null
    $script:logStarted = $true
    $script:logFallbackFolder = $fallbackFolder
}

function Write-Log([string]$line) {
    if (-not $script:logStarted) { return }
    if (-not $script:logWriter) {
        if (-not (Open-Log $script:logFallbackFolder)) { return }
    }
    try {
        $script:logWriter.WriteLine($line)
        $script:logWriter.Flush()
    } catch {}
}

# The log prefers the new folder of this run. When the first write already chose the
# fallback folder, this is a no-op (the log is one file, lines are never split).
function Move-LogToFolder([string]$folder) {
    if ($script:logWriter) { return }
    [void](Open-Log $folder)
}

function Close-Log {
    if ($script:logWriter) {
        try { $script:logWriter.Flush() } catch {}
        try { $script:logWriter.Dispose() } catch {}
    }
    $script:logWriter = $null
}

# Opens the log when a new folder is made, so the log lands inside it (plan 1.2).
# Called by Invoke-Move right after New-FolderLong succeeds for the first new folder.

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
    $script:logPath = $null
    if (@($movePlan).Count -gt 0) { Start-Log $movePath }
    else { $script:logStarted = $false }
    $planList = @($movePlan)
    foreach ($idx in 0..($planList.Count - 1)) {
        if ($CancelCheck -and (& $CancelCheck)) {
            $cancelled = $true
            Write-Log 'CANCELLED - the move stopped before this item'
            break
        }
        $item = $planList[$idx]
        if ($OnProgress) { & $OnProgress ($idx + 1) $planList.Count }
        if ($DryRun) {
            $dryExtra = @($item.Extra).Count
            Write-Log ("DRY     " + $item.Video.FullName + "  ->  " + $item.Folder.FullName)
            if ($item.IsNew) { Write-Log ("DRY     new folder " + $item.Folder.FullName) }
            foreach ($e in $item.Extra) { Write-Log ("DRY     " + $e.FullName + "  ->  " + $item.Folder.FullName) }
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
                        Move-LogToFolder $newHome
                    }
                    Write-Log ("MADE   " + $item.Folder.FullName)
                }
            }
            $srcSize = -1
            try { $srcSize = $item.Video.Length } catch { $srcSize = -1 }
            Move-Long $item.Video $item.Folder $srcSize
            Write-Log ("MOVED  " + $item.Video.FullName + "  ->  " + $item.Folder.FullName)
            if ($item.IsSub) { $extraOk++ } else { $ok++ }
        } catch {
            if ($item.IsSub) { $extraFail++ } else { $fail++ }
            $msg = $_.Exception.Message
            if ($_.Exception.InnerException) { $msg = $_.Exception.InnerException.Message }
            $errors.Add([pscustomobject]@{ File = $item.Video.Name; Message = $msg; IsExtra = $false; ExtraCount = @($item.Extra).Count })
            Write-Log ("FAILED " + $item.Video.FullName + "  ->  " + $item.Folder.FullName + "  :  " + $msg)
            continue   # video not moved, so keep its subtitles beside it
        }
        foreach ($e in $item.Extra) {
            try {
                $srcSize = -1
                try { $srcSize = $e.Length } catch { $srcSize = -1 }
                Move-Long $e $item.Folder $srcSize
                Write-Log ("MOVED  " + $e.FullName + "  ->  " + $item.Folder.FullName)
                $extraOk++
            }
            catch {
                $extraFail++
                $msg = $_.Exception.Message
                if ($_.Exception.InnerException) { $msg = $_.Exception.InnerException.Message }
                $errors.Add([pscustomobject]@{ File = $e.Name; Message = $msg; IsExtra = $true; ExtraCount = 0 })
                Write-Log ("FAILED " + $e.FullName + "  ->  " + $item.Folder.FullName + "  :  " + $msg)
            }
        }
    }
    Close-Log
    # If the log never opened (no writes), $script:logPath stays $null on purpose.
    [pscustomobject]@{ Ok = $ok; Fail = $fail; ExtraOk = $extraOk; ExtraFail = $extraFail; Errors = $errors; LogPath = $script:logPath; Cancelled = $cancelled }
}
