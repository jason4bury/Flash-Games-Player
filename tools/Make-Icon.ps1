<#
.SYNOPSIS
    Draws Flash Games Player's icon: a white lightning bolt on a solid rounded tile in the app's colour.

.DESCRIPTION
    Writes assets\Flash-Games-Player.ico (16, 20, 24, 32, 40, 48, 64 and 256 pixels, each drawn at its own size so
    small ones stay sharp) and assets\Flash-Games-Player.png (256 pixels, for the README and About box). The tile
    fills the whole square, so the taskbar icon is full size and solid. The colour is read from
    $script:AccentColour in src\Flash-Games-Player.ps1, so it's kept in one place; -Colour overrides it.

.EXAMPLE
    .\tools\Make-Icon.ps1

.NOTES
    Copyright (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
#>

#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidatePattern('^#[0-9A-Fa-f]{6}$')][string]$Colour,
    [string]$OutDir
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
if (-not $OutDir) { $OutDir = Join-Path $root 'assets' }
if (-not $Colour) {
    $m = Select-String -LiteralPath (Join-Path $root 'src\Flash-Games-Player.ps1') -Pattern "^\`$script:AccentColour\s*=\s*'(#[0-9A-Fa-f]{6})'" | Select-Object -First 1
    if (-not $m) { throw 'No $script:AccentColour line in src\Flash-Games-Player.ps1: pass -Colour.' }
    $Colour = $m.Matches[0].Groups[1].Value
}
Add-Type -AssemblyName System.Drawing

function New-RoundRect([single]$X, [single]$Y, [single]$W, [single]$H, [single]$R) {
    $p = New-Object Drawing.Drawing2D.GraphicsPath
    $d = 2 * $R
    $p.AddArc($X, $Y, $d, $d, 180, 90); $p.AddArc($X + $W - $d, $Y, $d, $d, 270, 90)
    $p.AddArc($X + $W - $d, $Y + $H - $d, $d, $d, 0, 90); $p.AddArc($X, $Y + $H - $d, $d, $d, 90, 90); $p.CloseFigure()
    return $p
}

function New-IconImage([int]$Size) {
    $bmp = New-Object Drawing.Bitmap $Size, $Size, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.InterpolationMode = 'HighQualityBicubic'; $g.PixelOffsetMode = 'HighQuality'
    $g.Clear([Drawing.Color]::Transparent)
    $s = [single]$Size
    $base = [Drawing.ColorTranslator]::FromHtml($Colour)
    $top = [Drawing.Color]::FromArgb(255, [Math]::Min(255, $base.R + 36), [Math]::Min(255, $base.G + 36), [Math]::Min(255, $base.B + 36))
    $small = $Size -le 24

    # The tile: the whole square, rounded corners (less rounded when tiny, so the corners stay filled).
    $r = if ($small) { $s * 0.16 } else { $s * 0.2 }
    $brush = New-Object Drawing.Drawing2D.LinearGradientBrush (New-Object Drawing.RectangleF 0, 0, $s, $s), $top, $base, 90.0
    $g.FillPath($brush, (New-RoundRect 0 0 $s $s $r))

    # The lightning bolt (Flash): one solid white shape, the same at every size so it stays clear on the taskbar.
    $pts = @(@(0.52, 0.10), @(0.30, 0.55), @(0.47, 0.55), @(0.40, 0.90), @(0.72, 0.43), @(0.55, 0.43), @(0.70, 0.10)) |
        ForEach-Object { New-Object Drawing.PointF ([single]($_[0] * $s)), ([single]($_[1] * $s)) }
    $g.FillPolygon([Drawing.Brushes]::White, [Drawing.PointF[]]$pts)
    $g.Dispose()
    return $bmp
}

$sizes = 16, 20, 24, 32, 40, 48, 64, 256
$images = foreach ($sz in $sizes) {
    $img = New-IconImage $sz
    $ms = New-Object IO.MemoryStream
    if ($sz -le 64) {
        # Small sizes as plain 32-bit DIBs (what the taskbar reads best), the big one as PNG.
        $bw = New-Object IO.BinaryWriter $ms
        $bw.Write([uint32]40); $bw.Write([int32]$sz); $bw.Write([int32]($sz * 2)); $bw.Write([uint16]1); $bw.Write([uint16]32)
        $bw.Write([uint32]0); $bw.Write([uint32]0); $bw.Write([int32]0); $bw.Write([int32]0); $bw.Write([uint32]0); $bw.Write([uint32]0)
        for ($y = $sz - 1; $y -ge 0; $y--) { for ($x = 0; $x -lt $sz; $x++) { $c = $img.GetPixel($x, $y); $bw.Write([byte]$c.B); $bw.Write([byte]$c.G); $bw.Write([byte]$c.R); $bw.Write([byte]$c.A) } }
        $maskRow = [int]([Math]::Ceiling($sz / 32.0) * 4)
        $bw.Write((New-Object byte[] ($maskRow * $sz)))
        $bw.Flush()
    } else {
        $img.Save($ms, [Drawing.Imaging.ImageFormat]::Png)
        $img.Save((Join-Path $OutDir 'Flash-Games-Player.png'), [Drawing.Imaging.ImageFormat]::Png)
    }
    $img.Dispose()
    , $ms.ToArray()
}
$out = New-Object IO.MemoryStream
$w = New-Object IO.BinaryWriter $out
$w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $sz = $sizes[$i]; $len = $images[$i].Length
    $w.Write([byte]($sz % 256)); $w.Write([byte]($sz % 256)); $w.Write([byte]0); $w.Write([byte]0)
    $w.Write([uint16]1); $w.Write([uint16]32); $w.Write([uint32]$len); $w.Write([uint32]$offset)
    $offset += $len
}
foreach ($b in $images) { $w.Write($b) }
$w.Flush()
[IO.File]::WriteAllBytes((Join-Path $OutDir 'Flash-Games-Player.ico'), $out.ToArray())
Write-Output "Flash-Games-Player.ico ($($sizes -join ', ') px) and Flash-Games-Player.png in $OutDir, colour $Colour"

