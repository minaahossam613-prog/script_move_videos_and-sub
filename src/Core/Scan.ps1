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
    foreach ($f in $folders) { $folderTok[$f.FullName] = @(Get-Tokens $f.Name) }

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
        $vt = @(Get-Tokens $v.BaseName)
        $best = $null; $bestScore = 0; $bestLen = 0
        foreach ($f in $folders) {
            $ft = $folderTok[$f.FullName]
            $score = Get-MatchScore $vt $ft
            if ($score -eq 0) { continue }
            # On a tie, prefer the more specific folder (more words in its name)
            if ($score -gt $bestScore -or ($score -eq $bestScore -and $ft.Count -gt $bestLen)) {
                $bestScore = $score; $best = $f; $bestLen = $ft.Count
            }
        }
        if ($best -and $bestScore -ge $c.Threshold) {
            $cm = @(Get-CompanionMatches $v $othersInfo)
            $plan += [pscustomobject]@{ Video = $v; Folder = $best; Score = [math]::Round($bestScore * 100); Extra = @($cm | ForEach-Object { $_.File }); ExtraScores = @($cm | ForEach-Object { $_.Score }); IsSub = $false; IsNew = $false }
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
            $plan += [pscustomobject]@{ Video = $v; Folder = $target; Score = 0; Extra = @($cm | ForEach-Object { $_.File }); ExtraScores = @($cm | ForEach-Object { $_.Score }); IsSub = $false; IsNew = [bool]$target.IsNew }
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

    $orphanExts = @($c.SubExts | Where-Object { $_ -ne '.txt' -and $_ -ne '.xml' -and $_ -ne '.json3' })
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
            $plan += [pscustomobject]@{ Video = $o; Folder = $dest; Score = 100; Extra = @(); ExtraScores = @(); IsSub = $true; IsNew = $false }
            [void]$moving.Add($o.FullName)
        }
    }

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
        Folders      = $folders.Count
        SubFiles     = $subFiles.Count
        SubUnmatched = @($subUnmatched)
        SubWillMove  = $subWillMove
    }
}

