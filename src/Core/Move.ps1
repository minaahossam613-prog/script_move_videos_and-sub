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
