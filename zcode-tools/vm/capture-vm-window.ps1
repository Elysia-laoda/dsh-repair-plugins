$ErrorActionPreference = "Continue"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
[StructLayout(LayoutKind.Sequential)] public struct Rct { public int Left, Top, Right, Bottom; }
public static class Cap {
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out Rct r);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint flags);
}
"@

# PrintWindow(PW_RENDERFULLCONTENT=2) captures occluded windows; only window
# capture works on this PC (GDI full-screen capture is always black here).
$p = Get-Process -ErrorAction SilentlyContinue | Where-Object {
    $_.MainWindowHandle -ne 0 -and $_.MainWindowTitle -like "*Arch Linux*" } | Select-Object -First 1
if (-not $p) { Write-Output "no Arch Linux VM window found"; exit 0 }
$h = $p.MainWindowHandle

$r = New-Object Rct
[Cap]::GetWindowRect($h, [ref]$r) | Out-Null
$w = $r.Right - $r.Left
$ht = $r.Bottom - $r.Top
Write-Output ("window: {0}  {1}x{2}" -f $p.MainWindowTitle, $w, $ht)

$bmp = New-Object System.Drawing.Bitmap($w, $ht)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$hdc = $g.GetHdc()
try { [Cap]::PrintWindow($h, $hdc, 2) | Out-Null } finally { $g.ReleaseHdc($hdc) }
$g.Dispose()

$out = "D:\VMs\arch-vm\vm-window.png"
$bmp.Save($out, [System.Drawing.Imaging.ImageFormat]::Png)
$bmp.Dispose()
Write-Output "saved: $out"
