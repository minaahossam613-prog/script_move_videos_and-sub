# Checks that the .exe build really wrote a new file.
# A silent ps2exe failure leaves the old file in place, so the build must stop.
function Assert-ExeOutput([string]$Path, [datetime]$Since) {
    if (-not (Test-Path -LiteralPath $Path)) {
        throw "The .exe was not written: $Path"
    }
    $info = Get-Item -LiteralPath $Path
    if ($info.Length -le 0) {
        throw "The .exe file is empty: $Path"
    }
    if ($info.LastWriteTime -lt $Since.AddSeconds(-2)) {
        throw "The .exe was not rebuilt. The file is older than this build: $Path"
    }
    return $info
}
