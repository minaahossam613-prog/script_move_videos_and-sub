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
