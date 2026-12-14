# ================= Step A: scan a folder and build the plan =================
# Returns one object for the screen mode and for the window, so both behave the same.
function Get-ScanResult([string]$scanPath, [string]$langMode) {
    $c = $script:Config
    $p = $scanPath
    if ($p -and $p.Length -gt 3) { $p = $p.TrimEnd('\') }
    if ($p) { $p = [IO.Path]::GetFullPath($p) }
    if (-not (Test-Path -LiteralPath $p -PathType Container)) { throw "Folder not found: '$p'" }

    $folders   = @(Get-ChildItem -LiteralPath $p -Directory)
    $folderTok = @{}
    foreach ($f in $folders) { $folderTok[$f.FullName] = @(Get-ScoreTokens $f.Name) }

    $allVideos = @(Get-ChildItem -LiteralPath $p -File | Where-Object { $c.Exts -contains $_.Extension.ToLower() })
    $videos    = @($allVideos | Where-Object { Test-Lang $_.BaseName $langMode })
    $others    = @(Get-ChildItem -LiteralPath $p -File | Where-Object { $c.Exts -notcontains $_.Extension.ToLower() -and $_.FullName -ne $env:BATFILE })

    $othersInfo = @($others | ForEach-Object {
        [pscustomobject]@{ File = $_; Keys = @(Get-Stems $_.Name | ForEach-Object { Get-Key $_ } | Where-Object { $_ }) }
    })
    $skipped = $allVideos.Count - $videos.Count

    $plan = @(); $noMatch = @()
    $newFolders = @{}   # name (lower case) -> the folder object that the move will create
    foreach ($v in $videos) {
        $vt = @(Get-ScoreTokens $v.BaseName)
        $best = $null; $bestScore = 0; $bestLen = 0; $tieFolders = @()
        foreach ($f in $folders) {
            $ft = $folderTok[$f.FullName]
            $score = Get-MatchScore $vt $ft
            if ($score -eq 0) { continue }
            # On a score tie, prefer the more specific folder (more words in its name)
            if (-not $best -or $score -gt $bestScore -or ($score -eq $bestScore -and $ft.Count -gt $bestLen)) {
                $bestScore = $score; $best = $f; $bestLen = $ft.Count; $tieFolders = @($f)
            }
            elseif ($score -eq $bestScore -and $ft.Count -eq $bestLen) {
                # An exact tie (same score and same word count) is kept, not decided silently (plan 2.2)
                if ($tieFolders -notcontains $f) { $tieFolders += $f }
            }
        }
        $isTie = ($tieFolders.Count -gt 1 -and $bestScore -ge $c.Threshold)
        if ($isTie) {
            $cm = @(Get-CompanionMatches $v $othersInfo)
            $plan += [pscustomobject]@{ Video = $v; Folder = $tieFolders[0]; Score = [math]::Round($bestScore * 100); Extra = @($cm | ForEach-Object { $_.File }); ExtraScores = @($cm | ForEach-Object { $_.Score }); ExtraExact = @($cm | ForEach-Object { [bool]$_.Exact }); IsSub = $false; IsNew = $false; Tie = $true; TieFolders = @($tieFolders) }
        }
        elseif ($best -and $bestScore -ge $c.Threshold) {
            $cm = @(Get-CompanionMatches $v $othersInfo)
            $plan += [pscustomobject]@{ Video = $v; Folder = $best; Score = [math]::Round($bestScore * 100); Extra = @($cm | ForEach-Object { $_.File }); ExtraScores = @($cm | ForEach-Object { $_.Score }); ExtraExact = @($cm | ForEach-Object { [bool]$_.Exact }); IsSub = $false; IsNew = $false; Tie = $false; TieFolders = @() }
        }
        elseif ($c.CreateFolder) {
            # No folder matches: the video gets its own folder, made at move time
            $name = Get-FolderName $v.Name
            $key  = $name.ToLower()
            $target = $null
            if ($newFolders.ContainsKey($key)) { $target = $newFolders[$key] }
            if (-not $target) {
                $same = @($folders | Where-Object { $_.Name -eq $name })
                if ($same.Count -gt 0) { $target = $same[0] }
                else { $target = [pscustomobject]@{ Name = $name; FullName = (Join-Path $p $name); IsNew = $true } }
                $newFolders[$key] = $target
            }
            $cm = @(Get-CompanionMatches $v $othersInfo)
            $plan += [pscustomobject]@{ Video = $v; Folder = $target; Score = 0; Extra = @($cm | ForEach-Object { $_.File }); ExtraScores = @($cm | ForEach-Object { $_.Score }); ExtraExact = @($cm | ForEach-Object { [bool]$_.Exact }); IsSub = $false; IsNew = [bool]$target.IsNew; Tie = $false; TieFolders = @() }
        }
        else {
            $noMatch += $v.Name
        }
    }

    # ---- Subtitles left behind in the main folder without their video (e.g. the video was moved in an earlier run) ----
    # A companion file belongs to at most one video: a tie goes to nobody (plan 1.1).
    Resolve-CompanionOverlaps $plan

    $moving = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($item in $plan) { foreach ($e in $item.Extra) { [void]$moving.Add($e.FullName) } }

    # Plan 2.3: every subtitle extension follows the same orphan rule (.txt/.xml/.json3 included).
    $orphanExts = @($c.SubExts)
    $orphans = @($others | Where-Object { $orphanExts -contains $_.Extension.ToLower() -and -not $moving.Contains($_.FullName) })
    if ($orphans.Count -gt 0) {
        # every video that is already in place: name -> the exact directory that holds it (main folder included)
        $inFolders = @{}
        foreach ($f in $folders) {
            Get-ChildItem -LiteralPath $f.FullName -File -Recurse -ErrorAction SilentlyContinue |
                Where-Object { $c.Exts -contains $_.Extension.ToLower() } |
                ForEach-Object { $k = Get-Key $_.BaseName; if ($k -and -not $inFolders.ContainsKey($k)) { $inFolders[$k] = $_.Directory } }
        }
        foreach ($v in $allVideos) {
            $k = Get-Key $v.BaseName
            if ($k -and -not $inFolders.ContainsKey($k)) { $inFolders[$k] = $v.Directory }
        }
        foreach ($o in $orphans) {
            if (-not (Test-Lang ([IO.Path]::GetFileNameWithoutExtension($o.Name)) $langMode)) { continue }
            $dest = $null
            foreach ($stem in (Get-Stems $o.Name)) {
                $k = Get-Key $stem
                if ($k -and $inFolders.ContainsKey($k)) { $dest = $inFolders[$k]; break }
            }
            # No video anywhere: leave the subtitle alone. A subtitle never moves without its video.
            if (-not $dest) { continue }
            # The video is still in the main folder: leave the subtitle beside it.
            if ($dest.FullName.TrimEnd('\') -eq $p.TrimEnd('\')) { continue }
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
    $subFiles     = @($others | Where-Object { $c.SubExts -contains $_.Extension.ToLower() })
    $subUnmatched = @($subFiles | Where-Object { -not $moving.Contains($_.FullName) })
    $subWillMove  = $subFiles.Count - $subUnmatched.Count

    $modeName = @{ A = 'All languages'; R = 'Arabic only'; E = 'Non-Arabic only' }[$langMode]
    [pscustomobject]@{
        Path         = $p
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
    }
}

