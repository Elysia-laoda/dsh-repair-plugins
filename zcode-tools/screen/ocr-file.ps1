param(
    [Parameter(Mandatory=$true)][string]$ImagePath
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

Add-Type -AssemblyName System.Runtime.WindowsRuntime

$asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and
    $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
})[0]
function Await($t, $rt) {
    $m = $asTaskGeneric.MakeGenericMethod($rt)
    $n = $m.Invoke($null, @($t)); $n.Wait(-1) | Out-Null; $n.Result
}

[Windows.Storage.StorageFile, Windows.Storage, ContentType=WindowsRuntime] | Out-Null
[Windows.Graphics.Imaging.BitmapDecoder, Windows.Graphics.Imaging, ContentType=WindowsRuntime] | Out-Null
[Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType=WindowsRuntime] | Out-Null
[Windows.Globalization.Language, Windows.Foundation, ContentType=WindowsRuntime] | Out-Null

$file    = Await ([Windows.Storage.StorageFile]::GetFileFromPathAsync($ImagePath)) ([Windows.Storage.StorageFile])
$stream  = Await ($file.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream])
$decoder = Await ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
$bitmap  = Await ($decoder.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])

Write-Output ("image  : {0}  ({1}x{2})" -f $ImagePath, $decoder.PixelWidth, $decoder.PixelHeight)

$engines = @()
$e = [Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages()
if ($e) { $engines += @{ Name = ("profile/" + $e.RecognizerLanguage.LanguageTag); Engine = $e } }
foreach ($lang in @("zh-Hans-CN", "en-US")) {
    try {
        $l = New-Object Windows.Globalization.Language $lang
        $eng = [Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage($l)
        if ($eng) { $engines += @{ Name = $lang; Engine = $eng } }
    } catch { }
}
if ($engines.Count -eq 0) { Write-Output "no OCR engine available at all"; exit 1 }

foreach ($item in $engines) {
    $res = Await ($item.Engine.RecognizeAsync($bitmap)) ([Windows.Media.Ocr.OcrResult])
    Write-Output ("--- OCR via {0} ---" -f $item.Name)
    foreach ($line in $res.Lines) { Write-Output $line.Text }
    Write-Output ("--- end ({0} lines) ---" -f $res.Lines.Count)
}
