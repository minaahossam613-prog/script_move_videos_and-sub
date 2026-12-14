# ================= Step A: scan a folder and build the plan =================
# Returns one object for the screen mode and for the window, so both behave the same.
# $OnProgress: scriptblock (done, total) called as the scan goes (plan 3.3).
# $CancelCheck: scriptblock that returns $true to stop the scan between videos (plan 3.3).
# Plan 4.3: $Config and $SelfPath come in as parameters, so a test can call the scan with
# its own values and no environment. A caller that gives none gets the program settings
# and the running file, so the old calls still work.
function Get-ScanResult([string]$scanPath, [string]$langMode, $OnProgress, $CancelCheck, $Config, [string]$SelfPath) {
    $cfg = $Config
    if (-not $cfg) { $cfg = $script:Config }
    $selfPath = $SelfPath
    if (-not $selfPath) { $selfPath = $env:BATFILE }
    $scanDir = $scanPath
    if ($scanDir -and $scanDir.Length -gt 3) { $scanDir = $scanDir.TrimEnd('\') }
    if ($scanDir) { $scanDir = [IO.Path]::GetFullPath($scanDir) }
    if (-not (Test-Path -LiteralPath $scanDir -PathType Container)) { throw "Folder not found: '$scanDir'" }

    $folders   = @(Get-ChildItem -LiteralPath $scanDir -Directory)
    $folderTok = @{}
    # Plan 3.1: an inverted word index. Each word points to the folders that carry it,
    # so a video only scores the folders that share at least one word with it.
    # A folder with no shared word scores 0, exactly as the full loop decided.
    $wordToFolders = @{}
    $folderByPath = @{}
    $folderTokSet = @{}
    foreach ($f in $folders) {
        $folderTokens = @(Get-ScoreTokens $f.Name)
        $folderTok[$f.FullName] = $folderTokens
        $folderByPath[$f.FullName] = $f
        $set = New-Object 'System.Collections.Generic.HashSet[string]'
        foreach ($w in $folderTokens) { [void]$set.Add($w) }
        $folderTokSet[$f.FullName] = $set
        foreach ($w in $folderTokens) {
            if (-not $wordToFolders.ContainsKey($w)) { $wordToFolders[$w] = New-Object 'System.Collections.Generic.HashSet[string]' }
            [void]$wordToFolders[$w].Add($f.FullName)
        }
    }

    $allVideos = @(Get-ChildItem -LiteralPath $scanDir -File | Where-Object { $cfg.Exts -contains $_.Extension.ToLower() })
    $videos    = @($allVideos | Where-Object { Test-Lang $_.BaseName $langMode })
    $others    = @(Get-ChildItem -LiteralPath $scanDir -File | Where-Object { $cfg.Exts -notcontains $_.Extension.ToLower() -and $_.FullName -ne $selfPath })

    # Plan 3.1: each other file gets its Keys and its score words once, here at the start.
    # Get-CompanionMatches then reuses them instead of recomputing them for every video.
    $othersInfo = @($others | ForEach-Object {
        $keys = @(Get-Stems $_.Name | ForEach-Object { Get-Key $_ } | Where-Object { $_ })
        [pscustomobject]@{
            File      = $_
            Keys      = $keys
            KeyScores = @($keys | ForEach-Object { @(Get-ScoreTokens $_) })
            Ext       = $_.Extension.ToLower()
        }
    })
    $skipped = $allVideos.Count - $videos.Count

    # Plan 3.1: inverted companion indexes, built once. Each score word and each exact key
    # points to the other files that carry it, so a video only scores its own candidates.
    # A word carried by more than a quarter of the other files is too common to narrow the
    # pool (for example "movie" in every name), so it is left out of the index. It still
    # counts in the score itself, so no result changes; candidates come from rarer words
    # or from the exact key.
    $compByKey = @{}
    $compByWord = @{}
    $wordCount = @{}
    foreach ($info in $othersInfo) {
        foreach ($k in $info.Keys) {
            if (-not $k) { continue }
            if (-not $compByKey.ContainsKey($k)) { $compByKey[$k] = @() }
            $compByKey[$k] += $info
        }
        $words = New-Object 'System.Collections.Generic.HashSet[string]'
        foreach ($ks in $info.KeyScores) { foreach ($w in $ks) { [void]$words.Add($w) } }
        foreach ($w in $words) {
            if (-not $wordCount.ContainsKey($w)) { $wordCount[$w] = 0 }
            $wordCount[$w]++
        }
    }
    $wordLimit = [math]::Max(8, [int]($othersInfo.Count / 4))
    foreach ($info in $othersInfo) {
        $words = New-Object 'System.Collections.Generic.HashSet[string]'
        foreach ($ks in $info.KeyScores) { foreach ($w in $ks) { [void]$words.Add($w) } }
        foreach ($w in $words) {
            if ($wordCount[$w] -gt $wordLimit) { continue }
            if (-not $compByWord.ContainsKey($w)) { $compByWord[$w] = @() }
            $compByWord[$w] += $info
        }
    }
    $script:CompanionIndex = [pscustomobject]@{ ByKey = $compByKey; ByWord = $compByWord }

    $plan = @(); $noMatch = @()
    $newFolders = @{}   # name (lower case) -> the folder object that the move will create
    $vi = 0
    foreach ($v in $videos) {
        $vi++
        if ($CancelCheck -and (& $CancelCheck)) { throw 'Scan cancelled.' }
        if ($OnProgress) { & $OnProgress $vi $videos.Count }
        $videoTokens = @(Get-ScoreTokens $v.BaseName)
        $best = $null; $bestScore = 0; $bestLen = 0; $tieFolders = @()
        $candidates = New-Object 'System.Collections.Generic.HashSet[string]'
        foreach ($w in $videoTokens) {
            if ($wordToFolders.ContainsKey($w)) {
                foreach ($fp in $wordToFolders[$w]) { [void]$candidates.Add($fp) }
            }
        }
        foreach ($f in $folders) {
            if (-not $candidates.Contains($f.FullName)) { continue }
            $folderTokens = $folderTok[$f.FullName]
            $score = Get-MatchScore $videoTokens $folderTokSet[$f.FullName]
            if ($score -eq 0) { continue }
            # On a score tie, prefer the more specific folder (more words in its name)
            if (-not $best -or $score -gt $bestScore -or ($score -eq $bestScore -and $folderTokens.Count -gt $bestLen)) {
                $bestScore = $score; $best = $f; $bestLen = $folderTokens.Count; $tieFolders = @($f)
            }
            elseif ($score -eq $bestScore -and $folderTokens.Count -eq $bestLen) {
                # An exact tie (same score and same word count) is kept, not decided silently (plan 2.2)
                if ($tieFolders -notcontains $f) { $tieFolders += $f }
            }
        }
        $isTie = ($tieFolders.Count -gt 1 -and $bestScore -ge $cfg.Threshold)
        if ($isTie) {
            $cm = @(Get-CompanionMatches $v $othersInfo)
            $plan += [pscustomobject]@{ Video = $v; Folder = $tieFolders[0]; Score = [math]::Round($bestScore * 100); Extra = @($cm | ForEach-Object { $_.File }); ExtraScores = @($cm | ForEach-Object { $_.Score }); ExtraExact = @($cm | ForEach-Object { [bool]$_.Exact }); IsSub = $false; IsNew = $false; Tie = $true; TieFolders = @($tieFolders) }
        }
        elseif ($best -and $bestScore -ge $cfg.Threshold) {
            $cm = @(Get-CompanionMatches $v $othersInfo)
            $plan += [pscustomobject]@{ Video = $v; Folder = $best; Score = [math]::Round($bestScore * 100); Extra = @($cm | ForEach-Object { $_.File }); ExtraScores = @($cm | ForEach-Object { $_.Score }); ExtraExact = @($cm | ForEach-Object { [bool]$_.Exact }); IsSub = $false; IsNew = $false; Tie = $false; TieFolders = @() }
        }
        elseif ($cfg.CreateFolder) {
            # No folder matches: the video gets its own folder, made at move time
            $name = Get-FolderName $v.Name
            $key  = $name.ToLower()
            $target = $null
            if ($newFolders.ContainsKey($key)) { $target = $newFolders[$key] }
            if (-not $target) {
                $same = @($folders | Where-Object { $_.Name -eq $name })
                if ($same.Count -gt 0) { $target = $same[0] }
                else { $target = [pscustomobject]@{ Name = $name; FullName = (Join-Path $scanDir $name); IsNew = $true } }
                $newFolders[$key] = $target
            }
            $cm = @(Get-CompanionMatches $v $othersInfo)
            $plan += [pscustomobject]@{ Video = $v; Folder = $target; Score = 0; Extra = @($cm | ForEach-Object { $_.File }); ExtraScores = @($cm | ForEach-Object { $_.Score }); ExtraExact = @($cm | ForEach-Object { [bool]$_.Exact }); IsSub = $false; IsNew = [bool]$target.IsNew; Tie = $false; TieFolders = @() }
        }
        else {
            $noMatch += $v.Name
        }
    }
    if ($OnProgress) { & $OnProgress $videos.Count $videos.Count }

    # ---- Subtitles left behind in the main folder without their video (e.g. the video was moved in an earlier run) ----
    # A companion file belongs to at most one video: a tie goes to nobody (plan 1.1).
    Resolve-CompanionOverlaps $plan

    $moving = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($item in $plan) { foreach ($e in $item.Extra) { [void]$moving.Add($e.FullName) } }

    # Plan 2.3: every subtitle extension follows the same orphan rule (.txt/.xml/.json3 included).
    $orphanExts = @($cfg.SubExts)
    $orphans = @($others | Where-Object { $orphanExts -contains $_.Extension.ToLower() -and -not $moving.Contains($_.FullName) })
    $folderIndexKeys = 0
    if ($orphans.Count -gt 0) {
        # Plan 3.2: one pass over every subfolder builds the index key -> folder once.
        # Every orphan subtitle reuses it. The first folder that holds a video wins.
        $inFolders = @{}
        foreach ($f in $folders) {
            if ($CancelCheck -and (& $CancelCheck)) { throw 'Scan cancelled.' }
            Get-ChildItem -LiteralPath $f.FullName -File -Recurse -ErrorAction SilentlyContinue |
                Where-Object { $cfg.Exts -contains $_.Extension.ToLower() } |
                ForEach-Object { $k = Get-Key $_.BaseName; if ($k -and -not $inFolders.ContainsKey($k)) { $inFolders[$k] = $_.Directory } }
        }
        foreach ($v in $allVideos) {
            $k = Get-Key $v.BaseName
            if ($k -and -not $inFolders.ContainsKey($k)) { $inFolders[$k] = $v.Directory }
        }
        $folderIndexKeys = $inFolders.Count
        foreach ($o in $orphans) {
            if ($CancelCheck -and (& $CancelCheck)) { throw 'Scan cancelled.' }
            if (-not (Test-Lang ([IO.Path]::GetFileNameWithoutExtension($o.Name)) $langMode)) { continue }
            $dest = $null
            foreach ($stem in (Get-Stems $o.Name)) {
                $k = Get-Key $stem
                if ($k -and $inFolders.ContainsKey($k)) { $dest = $inFolders[$k]; break }
            }
            # No video anywhere: leave the subtitle alone. A subtitle never moves without its video.
            if (-not $dest) { continue }
            # The video is still in the main folder: leave the subtitle beside it.
            if ($dest.FullName.TrimEnd('\') -eq $scanDir.TrimEnd('\')) { continue }
            $plan += [pscustomobject]@{ Video = $o; Folder = $dest; Score = 100; Extra = @(); ExtraScores = @(); ExtraExact = @(); IsSub = $true; IsNew = $false; Tie = $false; TieFolders = @() }
            [void]$moving.Add($o.FullName)
        }
    }

    # Plan 2.4: no file may appear twice in the whole plan. A duplicate is dropped and
    # counted in Skipped, with the reason kept in SkippedReasons for the screen.
    $skippedReasons = @()
    $seenPaths = New-Object 'System.Collections.Generic.HashSet[string]'
    $cleanPlan = @()
    foreach ($item in $plan) {
        if (-not $seenPaths.Add($item.Video.FullName)) {
            $skipped++
            $skippedReasons += "$($item.Video.Name): already in the plan (duplicate)"
            continue
        }
        $cleanExtras = @(); $cleanScores = @(); $cleanExact = @()
        for ($i = 0; $i -lt @($item.Extra).Count; $i++) {
            $e = $item.Extra[$i]
            if ($seenPaths.Add($e.FullName)) {
                $cleanExtras += $e
                $cleanScores += $item.ExtraScores[$i]
                $cleanExact  += $item.ExtraExact[$i]
            } else {
                $skipped++
                $skippedReasons += "$($e.Name): already in the plan (duplicate)"
            }
        }
        $item.Extra = $cleanExtras; $item.ExtraScores = $cleanScores; $item.ExtraExact = $cleanExact
        $cleanPlan += $item
    }
    $plan = $cleanPlan

    # Subtitle report (shown on screen)
    $subFiles     = @($others | Where-Object { $cfg.SubExts -contains $_.Extension.ToLower() })
    $subUnmatched = @($subFiles | Where-Object { -not $moving.Contains($_.FullName) })
    $subWillMove  = $subFiles.Count - $subUnmatched.Count

    $modeName = @{ A = 'All languages'; R = 'Arabic only'; E = 'Non-Arabic only' }[$langMode]
    [pscustomobject]@{
        Path         = $scanDir
        Mode         = $langMode
        ModeName     = $modeName
        Plan         = @($plan)
        NoMatch      = @($noMatch)
        Videos       = $videos.Count
        Skipped      = $skipped
        SkippedReasons = @($skippedReasons)
        Folders      = $folders.Count
        SubFiles     = $subFiles.Count
        SubUnmatched = @($subUnmatched)
        SubWillMove  = $subWillMove
        FolderIndexKeys = $folderIndexKeys
        CompanionCandidates = @($compByWord.Keys).Count
    }
    $script:CompanionIndex = $null
}
