# Match score: half precision (words of the video found in the folder),
# half coverage (words of the folder found in the video). A short folder name alone can not reach 100%.
function Get-MatchScore($videoTokens, $folderTokens) {
    if ($folderTokens.Count -eq 0 -or $videoTokens.Count -eq 0) { return 0 }
    $inter = @($videoTokens | Where-Object { $folderTokens -contains $_ }).Count
    if ($inter -eq 0) { return 0 }
    $precision = $inter / $videoTokens.Count
    $coverage  = $inter / $folderTokens.Count
    return (($precision + $coverage) / 2)
}

function Test-Lang([string]$name, [string]$langMode) {
    if ($langMode -eq 'R') { return ($name -match '\p{IsArabic}') }
    # English: any name without Arabic letters (Cyrillic, Chinese and others also pass)
    if ($langMode -eq 'E') { return ($name -notmatch '\p{IsArabic}') }
    return $true
}

# Finds the files that belong to a video: subtitles and pictures.
# A file belongs to the video when its name equals the video name (with up to two language tags),
# or when its words reach the minimum score of the video name. The second rule catches names
# that carry extra tags, for example: "[Arabic] Best Movies 2024 [site.com].srt".
# Returns scored matches: @{ File; Score } where Score is the companion-vs-video name score
# (1 for an exact name), so the caller can give each file to its single best video.
function Get-CompanionMatches($video, $othersInfo) {
    $c = $script:Config
    $key = Get-Key $video.BaseName
    if (-not $key) { return @() }
    $vt = @(Get-Tokens $video.BaseName)
    @($othersInfo | ForEach-Object {
        $ext = $_.File.Extension.ToLower()
        if (-not ($c.MoveAllSameName -or ($c.SubExts -contains $ext) -or ($c.ImgExts -contains $ext))) { return }
        $score = 0.0
        if ($_.Keys -contains $key) { $score = 1.0 }
        elseif ($c.MatchCompanions) {
            foreach ($k in $_.Keys) {
                if (-not $k) { continue }
                $s = Get-MatchScore $vt @(Get-Tokens $k)
                if ($s -gt $score) { $score = $s }
            }
            if ($score -lt $c.Threshold) { return }
        }
        else { return }
        [pscustomobject]@{ File = $_.File; Score = $score }
    })
}

# Files that belong to a video (the scored matches above, files only).
function Get-Companions($video, $othersInfo) {
    @(Get-CompanionMatches $video $othersInfo | ForEach-Object { $_.File })
}

# Gives each companion file to at most one video (plan 1.1): the highest name score wins;
# on a tie the file goes to nobody. $plan items carry .Extra and .ExtraScores (parallel arrays).
function Resolve-CompanionOverlaps($plan) {
    $best = @{}   # file path -> @{ Plan = item; Score = s; Tie = bool }
    foreach ($item in $plan) {
        if (-not $item.Extra -or $item.Extra.Count -eq 0) { continue }
        for ($i = 0; $i -lt $item.Extra.Count; $i++) {
            $path = $item.Extra[$i].FullName
            $score = $item.ExtraScores[$i]
            if (-not $best.ContainsKey($path)) {
                $best[$path] = @{ Item = $item; Score = $score; Tie = $false }
            } elseif ($score -gt $best[$path].Score) {
                $best[$path].Item = $item; $best[$path].Score = $score; $best[$path].Tie = $false
            } elseif ($score -eq $best[$path].Score) {
                $best[$path].Tie = $true
            }
        }
    }
    foreach ($item in $plan) {
        if (-not $item.Extra -or $item.Extra.Count -eq 0) { continue }
        $keepFiles = @(); $keepScores = @()
        for ($i = 0; $i -lt $item.Extra.Count; $i++) {
            $rec = $best[$item.Extra[$i].FullName]
            if (-not $rec.Tie -and [object]::ReferenceEquals($rec.Item, $item)) {
                $keepFiles += $item.Extra[$i]; $keepScores += $item.ExtraScores[$i]
            }
        }
        $item.Extra = $keepFiles; $item.ExtraScores = $keepScores
    }
}

