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

# ---- undo log: one line per moved or failed file ----
# The log goes inside the folder that the run made. When the run makes no new folder, the log
# goes in the scanned folder beside the videos. The lines are kept in memory and saved at the end.
$script:logPath  = $null
$script:logLines = $null
function Start-Log {
    $script:logPath  = $null
    $script:logLines = New-Object System.Collections.ArrayList
    [void]$script:logLines.Add('Move log - ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
}
function Write-Log([string]$line) {
    if (-not $script:logLines) { return }
    [void]$script:logLines.Add($line)
}
# $preferFolder = the new folder of this run (can be $null), $fallbackFolder = the scanned folder.
function Save-Log([string]$preferFolder, [string]$fallbackFolder) {
    if (-not $script:logLines -or $script:logLines.Count -eq 0) { return }
    $name  = 'move_log_' + (Get-Date -Format 'yyyyMMdd_HHmmss') + '.txt'
    $tries = @()
    if ($preferFolder)   { $tries += (Join-Path $preferFolder $name) }
    if ($fallbackFolder) { $tries += (Join-Path $fallbackFolder $name) }
    $utf8 = New-Object Text.UTF8Encoding($false)
    foreach ($path in $tries) {
        # the plain path first (works inside the .exe), then the long-path form
        foreach ($p in @($path, (Get-LongPath $path))) {
            try {
                [IO.File]::WriteAllLines($p, [string[]]$script:logLines, $utf8)
                $script:logPath = $path
                return
            } catch {}
        }
    }
}

# Moves every item of the plan. Returns the counts and the log path.
function Invoke-Move($movePlan, [string]$movePath) {
    $ok = 0; $fail = 0; $extraOk = 0; $extraFail = 0
    $errors = New-Object System.Collections.ArrayList
    $madeFolders = New-Object 'System.Collections.Generic.HashSet[string]'
    $newHome = $null   # the first new folder: the log goes inside it
    $script:logPath = $null
    if (@($movePlan).Count -gt 0) { Start-Log }
    foreach ($item in $movePlan) {
        try {
            # a folder that the scan proposed does not exist yet
            if ($item.Folder.IsNew -and $madeFolders.Add($item.Folder.FullName)) {
                if (New-FolderLong $item.Folder) { Write-Log ("MADE   " + $item.Folder.FullName) }
                if (-not $newHome) { $newHome = $item.Folder.FullName }
            }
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
    Save-Log $newHome $movePath
    [pscustomobject]@{ Ok = $ok; Fail = $fail; ExtraOk = $extraOk; ExtraFail = $extraFail; Errors = @($errors); LogPath = $script:logPath }
}

