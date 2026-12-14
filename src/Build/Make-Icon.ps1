# Draws the app icon (Mina.ico) with System.Drawing, so the project needs no image file.
# Run:  powershell -NoProfile -ExecutionPolicy Bypass -File .\src\Build\Make-Icon.ps1
param(
    [string]$Output = (Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'Mina.ico')
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

$sizes = @(16, 24, 32, 48, 64, 128, 256)

# One square icon: rounded gradient box with the name inside.
function New-IconBitmap([int]$Size) {
    $bmp = New-Object Drawing.Bitmap $Size, $Size
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode     = 'AntiAlias'
    $g.TextRenderingHint = 'AntiAliasGridFit'
    $g.Clear([Drawing.Color]::Transparent)

    # rounded square, indigo on top, sky blue at the bottom
    $pad = [int]($Size * 0.02)
    $rect = New-Object Drawing.Rectangle $pad, $pad, ($Size - 2 * $pad), ($Size - 2 * $pad)
    $radius = [int]($Size * 0.24)
    $path = New-Object Drawing.Drawing2D.GraphicsPath
    $d = $radius * 2
    $path.AddArc($rect.X, $rect.Y, $d, $d, 180, 90)
    $path.AddArc($rect.Right - $d, $rect.Y, $d, $d, 270, 90)
    $path.AddArc($rect.Right - $d, $rect.Bottom - $d, $d, $d, 0, 90)
    $path.AddArc($rect.X, $rect.Bottom - $d, $d, $d, 90, 90)
    $path.CloseFigure()

    $brush = New-Object Drawing.Drawing2D.LinearGradientBrush $rect,
        ([Drawing.Color]::FromArgb(255, 79, 70, 229)),
        ([Drawing.Color]::FromArgb(255, 14, 165, 233)),
        ([Drawing.Drawing2D.LinearGradientMode]::ForwardDiagonal)
    $g.FillPath($brush, $path)
    $brush.Dispose()
    $path.Dispose()

    # the name: "Mina" when there is room, "M" on the small sizes
    $text = 'M'
    $target = $Size * 0.40
    if ($Size -ge 48) { $text = 'Mina'; $target = $Size * 0.74 }
    $format = [Drawing.StringFormat]::GenericTypographic
    $format.Alignment = 'Center'
    $format.LineAlignment = 'Center'
    $font = New-Object Drawing.Font 'Segoe UI', ($Size * 0.5), ([Drawing.FontStyle]::Bold), ([Drawing.GraphicsUnit]::Pixel)

    # one measure, one smaller font: the word fits the box at every size
    $m = $g.MeasureString($text, $font, [int]::MaxValue, $format)
    if ($m.Width -gt $target) {
        $small = [math]::Max(4, $font.Size * $target / $m.Width)
        $font.Dispose()
        $font = New-Object Drawing.Font 'Segoe UI', $small, ([Drawing.FontStyle]::Bold), ([Drawing.GraphicsUnit]::Pixel)
    }
    $box = New-Object Drawing.RectangleF 0, 0, $Size, $Size
    $white = New-Object Drawing.SolidBrush ([Drawing.Color]::White)
    $g.DrawString($text, $font, $white, $box, $format)
    $white.Dispose()
    $font.Dispose()
    $g.Dispose()
    return $bmp
}

# 32-bit BMP payload for the .ico file (bottom-up BGRA rows + an empty AND mask)
function Get-BmpPayload([Drawing.Bitmap]$Bmp) {
    $s = $Bmp.Width
    $ms = New-Object IO.MemoryStream
    $bw = New-Object IO.BinaryWriter $ms
    $bw.Write([uint32]40)          # header size
    $bw.Write([int32]$s)           # width
    $bw.Write([int32]($s * 2))     # height, doubled for the mask
    $bw.Write([uint16]1)           # planes
    $bw.Write([uint16]32)          # bits per pixel
    $bw.Write([uint32]0)           # no compression
    $maskRow = [int](([math]::Floor(($s + 31) / 32)) * 4)
    $bw.Write([uint32]($s * $s * 4 + $maskRow * $s))
    $bw.Write([int32]0); $bw.Write([int32]0); $bw.Write([uint32]0); $bw.Write([uint32]0)   # dots per meter, colors used, colors important
    for ($y = $s - 1; $y -ge 0; $y--) {
        for ($x = 0; $x -lt $s; $x++) {
            $c = $Bmp.GetPixel($x, $y)
            $bw.Write([byte]$c.B); $bw.Write([byte]$c.G); $bw.Write([byte]$c.R); $bw.Write([byte]$c.A)
        }
    }
    $zeros = New-Object 'byte[]' ($maskRow * $s)
    $bw.Write($zeros)
    $bw.Flush()
    $bytes = $ms.ToArray()
    $bw.Dispose(); $ms.Dispose()
    return $bytes
}

function Get-PngPayload([Drawing.Bitmap]$Bmp) {
    $ms = New-Object IO.MemoryStream
    $Bmp.Save($ms, [Drawing.Imaging.ImageFormat]::Png)
    $bytes = $ms.ToArray()
    $ms.Dispose()
    return $bytes
}

$images = @()
foreach ($s in $sizes) {
    $bmp = New-IconBitmap $s
    # small sizes use a BMP entry, 128 and 256 use PNG (Vista and later read it)
    if ($s -ge 128) { $data = Get-PngPayload $bmp } else { $data = Get-BmpPayload $bmp }
    $images += [pscustomobject]@{ Size = $s; Data = $data }
    $bmp.Dispose()
}

$fs = [IO.File]::Create($Output)
$w = New-Object IO.BinaryWriter $fs
$w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$images.Count)   # reserved, type = icon, count
$offset = 6 + 16 * $images.Count
foreach ($img in $images) {
    $dim = $img.Size
    if ($dim -ge 256) { $dim = 0 }                                            # 0 means 256
    $w.Write([byte]$dim); $w.Write([byte]$dim)
    $w.Write([byte]0); $w.Write([byte]0)
    $w.Write([uint16]1); $w.Write([uint16]32)
    $w.Write([uint32]$img.Data.Length)
    $w.Write([uint32]$offset)
    $offset += $img.Data.Length
}
foreach ($img in $images) { $w.Write([byte[]]$img.Data) }
$w.Flush(); $w.Dispose(); $fs.Dispose()

Write-Host ("Icon written: {0} ({1} sizes, {2:N0} bytes)" -f $Output, $images.Count, (Get-Item -LiteralPath $Output).Length)
