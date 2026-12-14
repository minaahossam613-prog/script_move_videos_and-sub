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
function Get-Companions($video, $othersInfo) {
    $c = $script:Config
    $key = Get-Key $video.BaseName
    if (-not $key) { return @() }
    $vt = @(Get-Tokens $video.BaseName)
    @($othersInfo | Where-Object {
        $ext = $_.File.Extension.ToLower()
        if (-not ($c.MoveAllSameName -or ($c.SubExts -contains $ext) -or ($c.ImgExts -contains $ext))) { return $false }
        if ($_.Keys -contains $key) { return $true }
        if ($c.MatchCompanions) {
            foreach ($k in $_.Keys) {
                if (-not $k) { continue }
                if ((Get-MatchScore $vt @(Get-Tokens $k)) -ge $c.Threshold) { return $true }
            }
        }
        $false
    } | ForEach-Object { $_.File })
}

