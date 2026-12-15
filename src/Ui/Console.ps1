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

