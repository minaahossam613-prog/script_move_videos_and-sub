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

# Words for the match score only (plan 2.1). Quality tokens (1080p, x264 ...) and years
# (1900-2099) are left out when $script:Config.IgnoreQualityTokens is on, so a name like
# "The.Movie.2024.1080p.x264.mp4" scores like "The Movie". When the setting is off, or
# when nothing but skipped words remains, the full word list is returned unchanged.
function Get-ScoreTokens([string]$s) {
    $t = @(Get-Tokens $s)
    $c = $script:Config
    if (-not $c -or -not $c.IgnoreQualityTokens) { return $t }
    $drop = @($c.QualityTokens)
    $kept = @($t | Where-Object {
        $w = $_
        if ($drop -contains $w) { $false }
        elseif ($w -match '^\d{4}$') { $n = [int]$w; ($n -lt 1900 -or $n -gt 2099) }
        else { $true }
    })
    if ($kept.Count -eq 0) { return $t }
    return $kept
}

# Comparable "key" of a name: normalized words only (ignores punctuation, case, Arabic letter variants)
function Get-Key([string]$s) {
    ([regex]::Matches((Normalize-Text $s), '[\p{L}\p{N}]+') | ForEach-Object { $_.Value }) -join ' '
}

# Folder name for a video that has no matching folder.
# Drops tags in brackets ([Arabic], (1080p), {x}), turns dots and underscores into spaces,
# removes characters that a folder name can not hold, and keeps the words in their order.
function Get-FolderName([string]$fileName) {
    $name = [IO.Path]::GetFileNameWithoutExtension($fileName)
    $name = $name -replace '\[[^\]]*\]', ' '
    $name = $name -replace '\([^\)]*\)', ' '
    $name = $name -replace '\{[^\}]*\}', ' '
    $name = $name -replace '[._]+', ' '
    $name = $name -replace '[<>:"/\\|?*]', ' '
    $name = $name -replace '\s+', ' '
    $name = $name.Trim(' ', '.', ',', ';', '-', '_')
    if ($name.Length -gt 120) {
        $name = $name.Substring(0, 120)
        $cut = $name.LastIndexOf(' ')
        if ($cut -gt 20) { $name = $name.Substring(0, $cut) }
        $name = $name.TrimEnd(' ', '.', ',', ';', '-', '_')
    }
    if (-not $name) { $name = 'New folder' }
    # Windows reserves these names as devices; a folder can not use them (plan 1.3)
    if ($name -match '^(?i)(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\..*)?$') { $name += '_' }
    $name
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

# Plan 5.5: folders that need an explicit Yes before a scan.
# True for the Windows folder or a folder inside it, a drive root, the user
# profile folder, and the folder that holds the user profiles (C:\Users).
# Normal folders inside the profile (Desktop, Downloads, Temp ...) are not sensitive.
function Test-SensitiveFolder([string]$Path) {
    if (-not $Path) { return $false }
    try { $full = [IO.Path]::GetFullPath($Path).TrimEnd('\', '/') } catch { return $false }
    if ($full -eq '') { return $false }
    $cmp = [StringComparison]::OrdinalIgnoreCase
    $root = [string][IO.Path]::GetPathRoot($full)
    if ($root -and $root.TrimEnd('\', '/').Equals($full, $cmp)) { return $true }   # C: or \\server\share
    $win = [string]$env:SystemRoot
    if ($win) {
        $win = [IO.Path]::GetFullPath($win).TrimEnd('\', '/')
        if ($full.Equals($win, $cmp) -or $full.StartsWith($win + '\', $cmp)) { return $true }
    }
    $profile = [string]$env:USERPROFILE
    if ($profile) {
        $profile = [IO.Path]::GetFullPath($profile).TrimEnd('\', '/')
        if ($full.Equals($profile, $cmp)) { return $true }
        $users = [IO.Path]::GetDirectoryName($profile)
        if ($users -and $full.Equals($users.TrimEnd('\', '/'), $cmp)) { return $true }
    }
    return $false
}

