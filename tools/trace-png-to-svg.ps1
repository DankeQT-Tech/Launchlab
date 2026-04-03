param(
  [Parameter(Mandatory = $true)]
  [string]$InputPath,

  [string]$OutputPath,

  [double]$BitmapThreshold = 0.45,
  [int]$ScaleFactor = 2,
  [switch]$InvertInput,
  [int]$TurdSize = 2,
  [double]$AlphaMax = 0.9,
  [double]$OptTolerance = 0.2,
  [string]$Color = '#FFFFFF',
  [switch]$KeepIntermediate
)

$ErrorActionPreference = 'Stop'

function Resolve-Tool {
  param(
    [string]$CommandName,
    [string[]]$Candidates
  )

  $cmd = Get-Command $CommandName -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }

  foreach ($candidate in $Candidates) {
    if (Test-Path $candidate) { return $candidate }
  }

  throw "Could not find $CommandName"
}

function Invoke-NativeChecked {
  param(
    [Parameter(Mandatory = $true)]
    [string]$FilePath,

    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$ArgumentList
  )

  & $FilePath @ArgumentList
  if ($LASTEXITCODE -ne 0) {
    throw "Command failed ($LASTEXITCODE): $FilePath $($ArgumentList -join ' ')"
  }
}

$repoRoot = Split-Path -Parent $PSScriptRoot
$inputFull = (Resolve-Path $InputPath).Path
if (-not $OutputPath) {
  $stem = [System.IO.Path]::GetFileNameWithoutExtension($inputFull)
  $OutputPath = Join-Path (Split-Path -Parent $inputFull) ($stem + '_traced.svg')
}
$outputFull = [System.IO.Path]::GetFullPath($OutputPath)

$magick = Resolve-Tool 'magick.exe' @('C:\Program Files\ImageMagick-7.1.2-Q16\magick.exe')
$potraceRoot = Join-Path $PSScriptRoot 'potrace\potrace-1.16.win64'
$mkbitmap = Join-Path $potraceRoot 'mkbitmap.exe'
$potrace = Join-Path $potraceRoot 'potrace.exe'
if (-not (Test-Path $mkbitmap)) { throw "Could not find $mkbitmap" }
if (-not (Test-Path $potrace)) { throw "Could not find $potrace" }

$workDir = Join-Path $PSScriptRoot 'png-trace\.work'
New-Item -ItemType Directory -Force -Path $workDir | Out-Null

$stem = [System.IO.Path]::GetFileNameWithoutExtension($inputFull)
$flatBmp = Join-Path $workDir ($stem + '_flat.bmp')
$pbm = Join-Path $workDir ($stem + '_clean.pbm')
$colorHex = $Color.Trim()
if (-not $colorHex.StartsWith('#')) { $colorHex = '#' + $colorHex }

Invoke-NativeChecked $magick `
  $inputFull `
  -background white `
  -alpha remove `
  -alpha off `
  -colorspace Gray `
  BMP3:$flatBmp

$mkbitmapArgs = @(
  '-o', $pbm,
  '-t', $BitmapThreshold,
  '-s', $ScaleFactor
)
if ($InvertInput) { $mkbitmapArgs += '-i' }
$mkbitmapArgs += $flatBmp
Invoke-NativeChecked $mkbitmap @mkbitmapArgs

Invoke-NativeChecked $potrace `
  '-s' `
  '--tight' `
  '--group' `
  '-t' $TurdSize `
  '-a' $AlphaMax `
  '-O' $OptTolerance `
  '-C' $colorHex `
  '-o' $outputFull `
  $pbm

if (-not $KeepIntermediate) {
  Remove-Item -LiteralPath $flatBmp -Force -ErrorAction SilentlyContinue
  Remove-Item -LiteralPath $pbm -Force -ErrorAction SilentlyContinue
}

Write-Host "SVG saved to $outputFull"
