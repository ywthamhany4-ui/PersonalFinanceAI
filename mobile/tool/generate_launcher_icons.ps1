param([string]$Source = (Join-Path $PSScriptRoot '../assets/branding/personal_finance_ai_launcher_icon.png'))

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$resourceRoot = Join-Path $PSScriptRoot '../android/app/src/main/res'
$background = [System.Drawing.ColorTranslator]::FromHtml('#002536')
$sourceImage = [System.Drawing.Bitmap]::FromFile((Resolve-Path -LiteralPath $Source).Path)

function New-BrandBitmap([int]$Size, [double]$Fraction, [bool]$Transparent) {
    $artWidth = [int]($Size * $Fraction)
    $artHeight = [int]($artWidth * 970 / 1024)
    $art = [System.Drawing.Bitmap]::new($artWidth, $artHeight, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $graphics = [System.Drawing.Graphics]::FromImage($art)
    try {
        $graphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $graphics.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        # Exclude the partially clipped lettering along the bottom of the source.
        $graphics.DrawImage($sourceImage, [System.Drawing.Rectangle]::new(0, 0, $artWidth, $artHeight), 0, 0, 1024, 970, [System.Drawing.GraphicsUnit]::Pixel)
    } finally { $graphics.Dispose() }
    try {
        $edge = [Math]::Max(1, [int]($artWidth * 0.018))
        for ($y = 0; $y -lt $artHeight; $y++) {
            for ($x = 0; $x -lt $artWidth; $x++) {
                $distance = [Math]::Min([Math]::Min($x, $artWidth - 1 - $x), [Math]::Min($y, $artHeight - 1 - $y))
                if ($distance -lt $edge) {
                    $pixel = $art.GetPixel($x, $y)
                    $art.SetPixel($x, $y, [System.Drawing.Color]::FromArgb([int](255 * $distance / $edge), $pixel.R, $pixel.G, $pixel.B))
                }
            }
        }
        $result = [System.Drawing.Bitmap]::new($Size, $Size, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
        $canvas = [System.Drawing.Graphics]::FromImage($result)
        try {
            if ($Transparent) { $canvas.Clear([System.Drawing.Color]::Transparent) } else { $canvas.Clear($background) }
            $canvas.DrawImageUnscaled($art, [int](($Size - $artWidth) / 2), [int](($Size - $artHeight) / 2))
        } finally { $canvas.Dispose() }
        return $result
    } finally { $art.Dispose() }
}

function Save-BrandBitmap([string]$RelativePath, [int]$Size, [double]$Fraction, [bool]$Transparent) {
    $path = Join-Path $resourceRoot $RelativePath
    [System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($path)) | Out-Null
    $bitmap = New-BrandBitmap $Size $Fraction $Transparent
    try { $bitmap.Save($path, [System.Drawing.Imaging.ImageFormat]::Png) } finally { $bitmap.Dispose() }
}

try {
    foreach ($entry in @(@('mdpi',48), @('hdpi',72), @('xhdpi',96), @('xxhdpi',144), @('xxxhdpi',192))) {
        Save-BrandBitmap "mipmap-$($entry[0])/ic_launcher.png" $entry[1] 0.94 $false
    }
    Save-BrandBitmap 'drawable-nodpi/launcher_foreground.png' 432 0.60 $true
    Save-BrandBitmap 'drawable-mdpi/brand_splash.png' 240 0.94 $true
} finally { $sourceImage.Dispose() }
