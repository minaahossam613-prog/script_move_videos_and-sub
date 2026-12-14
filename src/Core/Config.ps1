# ================= Settings =================
# The default values of this build. The window can change them, and the next Scan uses them.
# Plan 4.1: the defaults live only in this object. There are no loose variables to keep in step.
# A function reads $script:Config at call time, so a change in the window takes effect at the next Scan.
$script:Config = [pscustomobject]@{
    # 1.0 = every word of the shorter name must be in the other name
    Threshold       = 0.75
    Exts            = @('.mp4', '.mkv', '.avi', '.mov', '.wmv', '.flv', '.webm', '.m4v')
    # $true  -> ANY file with the same name moves too (subtitles, .nfo, thumbnails ...)
    # $false -> only subtitle files (all formats below) move with the video
    MoveAllSameName = $false
    # $true -> a video with no matching folder gets a new folder named after it
    CreateFolder    = $true
    # $true -> a subtitle or a picture also moves when its name reaches the score
    # $false -> only an exact name (with up to two language tags) moves a file
    MatchCompanions = $true
    ImgExts         = @('.jpg', '.jpeg', '.png', '.webp', '.bmp', '.gif', '.tif', '.tiff')
    SubExts         = @('.srt', '.vtt', '.ass', '.ssa', '.sub', '.idx', '.sup', '.smi', '.sami', '.sbv', '.ttml', '.dfxp', '.xml', '.stl', '.usf', '.mpl', '.jss', '.aqt', '.rt', '.pjs', '.lrc', '.scc', '.cap', '.itt', '.tt', '.ytt', '.srv1', '.srv2', '.srv3', '.json3', '.txt', '.psb', '.ssf', '.mks', '.vtt2')
    # Quality tokens and years are left out of the match score (plan 2.1).
    # Set IgnoreQualityTokens to $false to score them again. The year stays in a new folder name either way.
    IgnoreQualityTokens = $true
    QualityTokens   = @('480p', '720p', '1080p', '2160p', '4k', 'x264', 'x265', 'hevc', 'hdr', 'webrip', 'bluray', 'dvdrip')
}
