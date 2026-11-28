#requires -Version 5.1
<#
    usbwatch - passive USB link monitor.

    THE QUESTION IT ANSWERS
    KeyDiag measures whether individual keys deliver events. This answers the other
    half: did the keyboard ever disappear from the USB bus entirely?

      whole device leaves the bus and comes back -> cable, hub, or USB power management
      device never leaves the bus              -> the fault is inside the keyboard
                                                  (membrane, domes, PCB traces)

    HOW IT POLLS
    Get-PnpDevice costs ~1100 ms per call, which would make a 200 ms poll impossible
    and would miss short dropouts. This uses cfgmgr32 directly instead:

        CM_Locate_DevNodeW(id, flags=0)     flags 0 excludes phantoms, so a device
                                            that is off the bus returns CR_NO_SUCH_DEVNODE
        CM_Get_DevNode_Status(...)          separates "on bus" from "on bus but not running"

    Measured at ~0.2 ms for four nodes, so a 200 ms poll costs almost nothing and can
    catch a dropout that lasts a fifth of a second. The check was validated against
    three known-present and four known-absent device nodes before being relied on;
    see verify-presence.ps1.

    It changes nothing on the system. Leave it running while you reproduce the fault.

    USAGE
      pwsh -File usbwatch.ps1                    until Ctrl+C
      pwsh -File usbwatch.ps1 -Seconds 120
      pwsh -File usbwatch.ps1 -Minutes 20 -PollMs 200
      pwsh -File usbwatch.ps1 -Pattern 'VID_0738'

    Default patterns: the wired GK-905 keyboard (VID_0738) and the USB hubs the
    keyboard and mouse sit behind (VID_214B).
#>
param(
    [string]$Pattern = 'VID_0738,VID_214B',
    [string]$Log = '',
    [int]$Minutes = 0,
    [int]$Seconds = 0,
    [int]$PollMs = 200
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


$ErrorActionPreference = 'Continue'

$pats = @($Pattern.Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
if ($pats.Count -eq 0) { $pats = @('VID_0738') }

if (-not $Log -or $Log -eq '') {
    $Log = Join-Path $PSScriptRoot ('usbwatch-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')
}

$pinvoke = @'
using System;
using System.Runtime.InteropServices;

public static class CfgMgr
{
    [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)]
    private static extern int CM_Locate_DevNodeW(out uint pdnDevInst, string pDeviceID, uint ulFlags);

    [DllImport("cfgmgr32.dll")]
    private static extern int CM_Get_DevNode_Status(out uint pulStatus, out uint pulProblemNumber, uint dnDevInst, uint ulFlags);

    public static int Status(string deviceId)
    {
        uint dev;
        int r = CM_Locate_DevNodeW(out dev, deviceId, 0);
        if (r != 0) return r;
        uint st, pb;
        return CM_Get_DevNode_Status(out st, out pb, dev, 0);
    }
}
'@

try { Add-Type -TypeDefinition $pinvoke -Language CSharp } catch { }

function W([string]$s) {
    $line = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff') + '  ' + $s
    try { Add-Content -LiteralPath $Log -Value $line -Encoding UTF8 } catch { }
    Write-Host $line
}

function Find-MatchingIds {
    $out = New-Object System.Collections.ArrayList
    Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | ForEach-Object {
        $id = $_.InstanceId
        foreach ($p in $pats) {
            if ($id -like ('*' + $p + '*')) { [void]$out.Add($id); break }
        }
    }
    return $out
}

function Describe([int]$r) {
    if ($r -eq 0) { return 'ON BUS' }
    if ($r -eq 13) { return 'ABSENT' }
    return ('CONFIGRET ' + $r)
}

# ---------------------------------------------------------------- startup

W '=============================================================='
W 'usbwatch start'
W ('  patterns   : ' + ($pats -join ' | '))
W ('  poll       : ' + $PollMs + ' ms   (cfgmgr32, sub-millisecond)')
W ('  log        : ' + $Log)
W ('  host       : ' + $env:COMPUTERNAME)
W ('  started    : ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
W '=============================================================='

$state = @{}
$discovery = Find-MatchingIds
foreach ($id in $discovery) { $state[$id] = [CfgMgr]::Status($id) }

W ('watching ' + $state.Count + ' device node(s)')
foreach ($id in ($state.Keys | Sort-Object)) {
    W ('  ' + (Describe $state[$id]).PadRight(9) + '  ' + $id)
}
W '--- now reproduce the fault; leave this window open ---'

# ---------------------------------------------------------------- main loop

$start = Get-Date
$lastEvt = Get-Date
$lastDiscover = Get-Date
$polls = 0
$lost = 0
$back = 0
$probs = 0
$rediscovered = 0

while ($true) {
    Start-Sleep -Milliseconds $PollMs
    $polls++

    foreach ($id in @($state.Keys)) {
        $r = [CfgMgr]::Status($id)
        $prev = $state[$id]
        if ($r -eq $prev) { continue }

        if ($r -eq 0) {
            $back++
            W ('*** BACK ON BUS     ' + $id)
        } elseif ($r -eq 13) {
            $lost++
            W ('*** LEFT THE BUS    ' + $id)
        } else {
            $probs++
            W ('*** NOT RUNNING     ' + $id + '   configret=' + $r)
        }
        $state[$id] = $r
    }

    $now = Get-Date

    if (($now - $lastDiscover).TotalSeconds -ge 30) {
        $lastDiscover = $now
        foreach ($id in (Find-MatchingIds)) {
            if (-not $state.ContainsKey($id)) {
                $rediscovered++
                $state[$id] = -999
                W ('  new node appeared, now watched: ' + $id)
            }
        }
    }

    if (($now - $lastEvt).TotalSeconds -ge 10) {
        $from = $lastEvt.AddSeconds(-12)
        $lastEvt = $now
        try {
            Get-WinEvent -FilterHashtable @{
                LogName      = 'System'
                StartTime    = $from
                ProviderName = @('Microsoft-Windows-Kernel-PnP', 'USBHUB3', 'USBXHCI', 'HidUsb', 'usbhub')
            } -ErrorAction SilentlyContinue |
                ForEach-Object {
                    $m = ($_.Message -replace "`r?`n", ' | ')
                    W ('EVT  ' + $_.ProviderName + '  id=' + $_.Id + '  ' + $m)
                }
        } catch { }
    }

    if ($Seconds -gt 0 -and ($now - $start).TotalSeconds -ge $Seconds) { break }
    if ($Minutes -gt 0 -and ($now - $start).TotalMinutes -ge $Minutes) { break }
}

# ---------------------------------------------------------------- verdict

W '--------------------------------------------------------------'
W ('usbwatch stop   polls=' + $polls + '   leftbus=' + $lost + '   backonbus=' + $back +
  '   notrunning=' + $probs + '   newlywatched=' + $rediscovered)
W ('elapsed ' + [math]::Round(((Get-Date) - $start).TotalSeconds, 1) + ' s')

if ($lost -eq 0 -and $probs -eq 0) {
    W 'VERDICT: the keyboard never left the USB bus in this window.'
    W '         A cable, hub, or power fault would have shown up here, so the fault is'
    W '         inside the keyboard: membrane, domes, or PCB traces.'
} elseif ($lost -gt 0 -and $back -eq 0) {
    W 'VERDICT: the keyboard left the bus and did not come back.'
    W '         Check the cable and connector first, then the hub.'
} else {
    W 'VERDICT: the keyboard left the bus and rejoined it ' + $back + ' time(s).'
    W '         That is a link fault, not a membrane fault. Suspect, in order:'
    W '           1. the USB cable and its connector at both ends'
    W '           2. the hub it hangs off (try a port directly on the laptop)'
    W '           3. USB power management suspending the device'
}
W ('log kept at: ' + $Log)
W '=============================================================='
