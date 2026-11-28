# ClipBridge.ps1 — Windows side of the host<->VM clipboard bridge.
#
# VMware's official clipboard channel does not work on Wayland guests
# (open-vm-tools issue #443; VMware docs: "not working with Wayland"), and
# this VM runs Hyprland, which is Wayland-only. So the bridge is built on top
# of the already-working hgfs shared folder (D:\VMShare):
#
#   guest clipboard --(guest side watches)--> .clipsync-from-guest.txt --> Set-Clipboard
#   Get-Clipboard   --> .clipsync-from-host.txt  --> (guest side copies) --> guest clipboard
#
# Run in a hidden window (never write to the console here — a hidden
# PowerShell that writes to stdout can block). Log goes to clipbridge.log.
$S      = 'D:\VMShare'
$F_IN   = Join-Path $S '.clipsync-from-guest.txt'
$F_OUT  = Join-Path $S '.clipsync-from-host.txt'
$log    = Join-Path $PSScriptRoot 'clipbridge.log'

$lastHost = ''
$lastSelf = ''

# The clipboard routinely carries credentials (API keys being pasted around), and
# this log used to keep the first 40 chars of every value in plaintext. Mask
# anything that looks like a key before it is ever written.
function Format-LogText([string]$s) {
    $t = $s.Substring(0, [Math]::Min(40, $s.Length))
    return [regex]::Replace($t, 'sk-[A-Za-z0-9_-]{16,}', 'sk-***REDACTED***')
}

# Append as UTF-8 (no BOM) regardless of the host PowerShell version: 5.1's
# Add-Content writes ANSI on a Chinese system, which mangles every 中文 line.
function Add-LogLine([string]$line) {
    [IO.File]::AppendAllText($log, $line + [Environment]::NewLine, (New-Object System.Text.UTF8Encoding($false)))
}

while ($true) {
    try {
        # guest -> host
        if (Test-Path -LiteralPath $F_IN) {
            $g = [IO.File]::ReadAllText($F_IN)
            if ($g -and $g -cne $lastHost -and $g -cne $lastSelf) {
                Set-Clipboard -Value $g
                $lastHost = $g
                Add-LogLine ("[in ] " + (Get-Date -Format 'HH:mm:ss') + " " + (Format-LogText $g))
            }
        }
        # host -> guest
        $h = Get-Clipboard -Raw -ErrorAction SilentlyContinue
        if ($h -and $h -cne $lastSelf -and $h -cne $lastHost) {
            [IO.File]::WriteAllText($F_OUT, $h)
            $lastSelf = $h
            Add-LogLine ("[out] " + (Get-Date -Format 'HH:mm:ss') + " " + (Format-LogText $h))
        }
    } catch { }
    Start-Sleep -Milliseconds 700
}
