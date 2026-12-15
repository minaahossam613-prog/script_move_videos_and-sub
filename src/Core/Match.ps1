# Match score: half precision (words of the video found in the folder),
# half coverage (words of the folder found in the video). A short folder name alone can not reach 100%.
function Get-MatchScore($videoTokens, $folderTokens) {
    if ($folderTokens.Count -eq 0 -or $videoTokens.Count -eq 0) { return 0 }
    $set = $null
    # A HashSet scores in constant time per word; a plain array scan is slow on big folders (plan 3.1).
    if ($folderTokens -is [System.Collections.Generic.HashSet[string]]) { $set = $folderTokens }
    else {
        $set = New-Object 'System.Collections.Generic.HashSet[string]'
        foreach ($w in $folderTokens) { [void]$set.Add($w) }
    }
    $inter = 0
    foreach ($w in $videoTokens) { if ($set.Contains($w)) { $inter++ } }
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
# Each entry of $othersInfo carries File, Keys, KeyScores, KeyCounts and Ext, computed once
# at the scan start (plan 3.1). Entries without KeyScores (older callers) are handled too.
# Entries from the scan also carry Idx, the entry's position in $othersInfo, which the
# index below uses so candidate gathering needs no string path work per video.
# When $script:CompanionIndex exists (built by the scan, plan 3.1), only its candidates
# are scored: files that share at least one score word. An exact-name file shares its
# words too, so the word index finds it. A file with no shared word scores 0, exactly as
# the full loop decided. While gathering candidates the scan counts, per file, how many
# video words it shares; a file whose score can never reach the threshold from that
# count is not scored at all. The count is an upper bound on the shared words of every
# key of the file, so the skip can never drop a file the full scoring would keep.
function Get-CompanionMatches($video, $othersInfo) {
    $c = $script:Config
    $key = Get-Key $video.BaseName
    if (-not $key) { return @() }
    $vt = @(Get-ScoreTokens $video.BaseName)
    $pool = $othersInfo
    $shared = $null
    $idx = $null
    if ($script:CompanionIndex) { $idx = $script:CompanionIndex }
    if ($idx) {
        $entries = $othersInfo
        if ($idx.PSObject.Properties.Name -contains 'Entries') { $entries = $idx.Entries }
        if ($entries -and $entries.Count -gt 0 -and @($entries[0].PSObject.Properties.Name) -contains 'Idx') {
            $shared = New-Object 'long[]' $entries.Count
            for ($i = 0; $i -lt $shared.Count; $i++) { $shared[$i] = -1 }
            $pool = New-Object 'System.Collections.Generic.List[object]'
            foreach ($w in $vt) {
                if ($idx.ByWord.ContainsKey($w)) {
                    foreach ($pos in $idx.ByWord[$w]) {
                        if ($pos -is [pscustomobject]) { $pos = [int]$pos.Idx }
                        else { $pos = [int]$pos }
                        if ($shared[$pos] -lt 0) { $shared[$pos] = 0; $pool.Add($entries[$pos]) }
                        $shared[$pos]++
                    }
                }
            }
            $pool = $pool.ToArray()
        } else {
            $seenPath = New-Object 'System.Collections.Generic.HashSet[string]'
            $shared = @{}
            $pool = @()
            foreach ($w in $vt) {
                if ($idx.ByWord.ContainsKey($w)) {
                    foreach ($info in $idx.ByWord[$w]) {
                        $path = $info.File.FullName
                        if ($seenPath.Add($path)) { $pool += $info; $shared[$path] = 1 }
                        else { $shared[$path]++ }
                    }
                }
            }
        }
    }
    $subSet = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($e in @($c.SubExts)) { [void]$subSet.Add([string]$e) }
    $imgSet = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($e in @($c.ImgExts)) { [void]$imgSet.Add([string]$e) }
    $results = New-Object 'System.Collections.Generic.List[object]'
    foreach ($info in $pool) {
        $ext = $info.Ext
        if (-not $ext) { $ext = $info.File.Extension.ToLower() }
        if (-not ($c.MoveAllSameName -or $subSet.Contains([string]$ext) -or $imgSet.Contains([string]$ext))) { continue }
        $score = 0.0
        $exact = $false
        $keys = $info.Keys
        if ($keys -contains $key) { $score = 1.0; $exact = $true }
        elseif ($c.MatchCompanions) {
            $keyScores = $info.KeyScores
            # Skip scoring only when the shared-word count proves the threshold is out of
            # reach: a key shares at most $sh video words and at most its own word count,
            # so its score is at most the bound below. No bound (no index, no cached
            # words, a missing entry) means no skip: the full scoring below decides.
            if ($shared -and $keyScores -and $vt.Count -gt 0) {
                $sh = -1
                if ($shared -is [long[]]) {
                    if ($null -ne $info.Idx) { $sh = $shared[[int]$info.Idx] }
                } else {
                    $candPath = $info.File.FullName
                    if ($shared.ContainsKey($candPath)) { $sh = [long]$shared[$candPath] }
                }
                if ($sh -ge 0) {
                    $possible = 0.0
                    $canBound = $true
                    $keyCounts = $info.KeyCounts
                    $nKeys = @($keys).Count
                    $nScores = @($keyScores).Count
                    $nCounts = 0
                    if ($null -ne $keyCounts) { $nCounts = @($keyCounts).Count }
                    for ($ki = 0; $ki -lt $nKeys; $ki++) {
                        if (-not $keys[$ki]) { continue }
                        if ($ki -ge $nScores) { $canBound = $false; break }
                        if ($null -ne $keyCounts) {
                            if ($ki -ge $nCounts) { $canBound = $false; break }
                            $kc = [int]$keyCounts[$ki]
                        } else { $kc = @($keyScores[$ki]).Count }
                        if ($kc -eq 0) { continue }
                        $m = [math]::Min($sh, [long]$kc)
                        $b = (($m / $vt.Count) + ($m / $kc)) / 2
                        if ($b -gt $possible) { $possible = $b }
                    }
                    if ($canBound -and $possible -lt $c.Threshold) { continue }
                }
            }
            for ($ki = 0; $ki -lt @($keys).Count; $ki++) {
                $k = $keys[$ki]
                if (-not $k) { continue }
                if ($keyScores -and $ki -lt @($keyScores).Count) { $kt = $keyScores[$ki] }
                else { $kt = @(Get-ScoreTokens $k) }
                $s = Get-MatchScore $vt $kt
                if ($s -gt $score) { $score = $s }
            }
            if ($score -lt $c.Threshold) { continue }
        }
        else { continue }
        $results.Add([pscustomobject]@{ File = $info.File; Score = $score; Exact = $exact })
    }
    return $results.ToArray()
}

# Files that belong to a video (the scored matches above, files only).
function Get-Companions($video, $othersInfo) {
    @(Get-CompanionMatches $video $othersInfo | ForEach-Object { $_.File })
}

# Gives each companion file to at most one video (plan 1.1): the highest name score wins;
# on a tie the file goes to nobody. An exact-name match beats a score match on a tie
# (plan 2.1 made the years drop out of the score, so both can be 1.0).
# $plan items carry .Extra, .ExtraScores and .ExtraExact (parallel arrays).
function Resolve-CompanionOverlaps($plan) {
    $best = @{}   # file path -> @{ Item; Score; Exact; Tie }
    foreach ($item in $plan) {
        if (-not $item.Extra -or $item.Extra.Count -eq 0) { continue }
        for ($i = 0; $i -lt $item.Extra.Count; $i++) {
            $path  = $item.Extra[$i].FullName
            $score = $item.ExtraScores[$i]
            $exact = $false
            if ($item.PSObject.Properties.Name -contains 'ExtraExact' -and $item.ExtraExact -and $i -lt @($item.ExtraExact).Count) { $exact = [bool]$item.ExtraExact[$i] }
            if (-not $best.ContainsKey($path)) {
                $best[$path] = @{ Item = $item; Score = $score; Exact = $exact; Tie = $false }
            } elseif ($score -gt $best[$path].Score) {
                $best[$path].Item = $item; $best[$path].Score = $score; $best[$path].Exact = $exact; $best[$path].Tie = $false
            } elseif ($score -eq $best[$path].Score) {
                if ($exact -and -not $best[$path].Exact) {
                    $best[$path].Item = $item; $best[$path].Exact = $true; $best[$path].Tie = $false
                } elseif ($best[$path].Exact -and -not $exact) {
                    $best[$path].Tie = $false
                } else {
                    $best[$path].Tie = $true
                }
            }
        }
    }
    foreach ($item in $plan) {
        if (-not $item.Extra -or $item.Extra.Count -eq 0) { continue }
        $keepFiles = @(); $keepScores = @(); $keepExact = @()
        for ($i = 0; $i -lt $item.Extra.Count; $i++) {
            $rec = $best[$item.Extra[$i].FullName]
            if (-not $rec.Tie -and [object]::ReferenceEquals($rec.Item, $item)) {
                $keepFiles += $item.Extra[$i]; $keepScores += $item.ExtraScores[$i]
                $e = $false
                if ($item.PSObject.Properties.Name -contains 'ExtraExact' -and $item.ExtraExact -and $i -lt @($item.ExtraExact).Count) { $e = [bool]$item.ExtraExact[$i] }
                $keepExact += $e
            }
        }
        $item.Extra = $keepFiles; $item.ExtraScores = $keepScores
        if ($item.PSObject.Properties.Name -contains 'ExtraExact') { $item.ExtraExact = $keepExact }
    }
}

