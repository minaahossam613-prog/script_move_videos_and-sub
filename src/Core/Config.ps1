# ================= Settings =================
# The default values of this build. The window can change them, and the next Scan uses them.
$Threshold = 0.75    # 1.0 = every word of the shorter name must be in the other name
$exts      = '.mp4','.mkv','.avi','.mov','.wmv','.flv','.webm','.m4v'

# Files that share the video's name (video.srt, video.ar.srt, video.en.forced.vtt ...) move together with it.
# $MoveAllSameName = $true  -> ANY file with the same name moves too (subtitles, .nfo, thumbnails ...)
# $MoveAllSameName = $false -> only subtitle files (all formats below) move with the video
$MoveAllSameName = $false
# $CreateFolder = $true -> a video with no matching folder gets a new folder named after it
$CreateFolder = $true
# Pictures that share the video name (poster.jpg, video.png ...) travel with the video too.
# $MatchCompanions = $true -> a subtitle or a picture also moves when its name reaches the score
# $MatchCompanions = $false -> only an exact name (with up to two language tags) moves a file
$MatchCompanions = $true
$imgExts   = '.jpg','.jpeg','.png','.webp','.bmp','.gif','.tif','.tiff'
$subExts   = '.srt','.vtt','.ass','.ssa','.sub','.idx','.sup','.smi','.sami','.sbv','.ttml','.dfxp','.xml','.stl','.usf','.mpl','.jss','.aqt','.rt','.pjs','.lrc','.scc','.cap','.itt','.tt','.ytt','.srv1','.srv2','.srv3','.json3','.txt','.psb','.ssf','.mks','.vtt2'

# Quality tokens and years are left out of the match score (plan 2.1).
# Set to $false to score them again. The year stays in a new folder name either way.
$IgnoreQualityTokens = $true
$qualityTokens = '480p','720p','1080p','2160p','4k','x264','x265','hevc','hdr','webrip','bluray','dvdrip'

# One object holds every value that the scan and the move use.
# A function reads $script:Config at call time, so a change in the window takes effect at the next Scan.
$script:Config = [pscustomobject]@{
    Threshold       = $Threshold
    Exts            = @($exts)
    MoveAllSameName = $MoveAllSameName
    CreateFolder    = $CreateFolder
    SubExts         = @($subExts)
    ImgExts         = @($imgExts)
    MatchCompanions = $MatchCompanions
    IgnoreQualityTokens = $IgnoreQualityTokens
    QualityTokens   = @($qualityTokens)
}
