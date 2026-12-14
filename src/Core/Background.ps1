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
    'Get-LongPath', 'New-FolderLong', 'Move-Long', 'Open-Log', 'Start-Log', 'Write-Log', 'Move-LogToFolder', 'Close-Log', 'Invoke-Move',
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
    [void]$parts.Add('$script:logPath = $null')
    [void]$parts.Add('$script:logWriter = $null')
    [void]$parts.Add('$script:logFallbackFolder = $null')
    [void]$parts.Add('$script:logStarted = $false')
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
