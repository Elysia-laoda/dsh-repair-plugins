param(
    [string]$TitleLike = 'DeepSeek Harness',
    [string]$OutDir = 'D:\ZCodeprojecttt\tools\dsh-desktop-verify\frames'
)
#psr7-selfroute-begin
# This script has to run under PowerShell 7. Launched by Windows PowerShell 5.1, it restarts
# itself in pwsh with the same arguments. That covers the callers a PATH shim cannot reach: a
# hardcoded System32 path, someone else's scheduled task, another program, a double-click in a
# guest. If pwsh is not installed the script simply continues on 5.1.
if ($PSVersionTable.PSEdition -ne 'Core') {
    $__psr7 = 'C:\Program Files\PowerShell\7\pwsh.exe'
    if (-not (Test-Path -LiteralPath $__psr7)) { $__psr7 = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\pwsh.exe' }
    if (Test-Path -LiteralPath $__psr7) {
        $__psrArg = @()
        $__psrFound = $false
        $__psrCmd = [Environment]::GetCommandLineArgs()
        for ($__psrI = 1; $__psrI -lt $__psrCmd.Count; $__psrI++) {
            $__psrHit = $false
            try { $__psrHit = ([IO.Path]::GetFullPath($__psrCmd[$__psrI].Replace('/', '\')) -ieq [IO.Path]::GetFullPath($PSCommandPath)) } catch { }
            if ($__psrHit) {
                $__psrFound = $true
                if ($__psrI + 1 -lt $__psrCmd.Count) { $__psrArg = $__psrCmd[($__psrI + 1)..($__psrCmd.Count - 1)] }
                break
            }
        }
        # Redirect only when the caller's own invocation can be rebuilt faithfully. Reached through
        # -Command ("& 'x.ps1' -Tag y") the path never appears as an argument of its own, and
        # restarting with no arguments would silently drop them -- worse than staying on 5.1.
        if ($__psrFound) {
            & $__psr7 -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath @__psrArg
            exit $LASTEXITCODE
        }
    }
}
#psr7-selfroute-end

# Capture one window through PrintWindow(PW_RENDERFULLCONTENT) and report pixel statistics.
# Full-screen GDI capture is all black on this machine, so window capture is the only route.
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
[StructLayout(LayoutKind.Sequential)] public struct Rct { public int Left, Top, Right, Bottom; }
public static class Cap {
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out Rct r);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint flags);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
}
"@

$p = Get-Process | Where-Object { $_.MainWindowHandle -ne 0 -and $_.MainWindowTitle -like "*$TitleLike*" } | Select-Object -First 1
if (-not $p) { Write-Output "no window matching '$TitleLike'"; exit 1 }
$h = $p.MainWindowHandle
Write-Output ("proc    : {0} (pid {1})" -f $p.ProcessName, $p.Id)
Write-Output ("title   : {0}" -f $p.MainWindowTitle)
Write-Output ("iconic  : {0}" -f [Cap]::IsIconic($h))
if ([Cap]::IsIconic($h)) { [Cap]::ShowWindow($h, 9) | Out-Null; Start-Sleep -Milliseconds 600 }

$r = New-Object Rct
[Cap]::GetWindowRect($h, [ref]$r) | Out-Null
$w = $r.Right - $r.Left; $ht = $r.Bottom - $r.Top
Write-Output ("window  : {0},{1}  {2} x {3}" -f $r.Left, $r.Top, $w, $ht)

$bmp = New-Object System.Drawing.Bitmap($w, $ht)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$hdc = $g.GetHdc()
try { $ok = [Cap]::PrintWindow($h, $hdc, 2) } finally { $g.ReleaseHdc($hdc) }
$g.Dispose()
Write-Output ("PrintWindow ok : {0}" -f $ok)

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$png = Join-Path $OutDir 'dsh-window.png'
$bmp.Save($png, [System.Drawing.Imaging.ImageFormat]::Png)

$sum = 0.0; $n = 0
$colors = New-Object 'System.Collections.Generic.HashSet[int]'
for ($y = 0; $y -lt $ht; $y += 4) {
    for ($x = 0; $x -lt $w; $x += 4) {
        $px = $bmp.GetPixel($x, $y)
        $sum += ($px.R * 0.299 + $px.G * 0.587 + $px.B * 0.114); $n++
        [void]$colors.Add(([int]$px.R -shl 16) -bor ([int]$px.G -shl 8) -bor [int]$px.B)
    }
}
Write-Output ("mean luminance : {0:N1}   (0 = all black, blank capture)" -f ($sum / $n))
Write-Output ("distinct colors: {0}   (1 = flat, nothing drawn)" -f $colors.Count)
$bmp.Dispose()
Write-Output ("saved   : {0}" -f $png)
