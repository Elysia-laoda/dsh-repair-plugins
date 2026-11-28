# Configures the Win11-Lab guest so the host can drive it over PowerShell Remoting.
#
# Why this exists: driving the guest with `vmrun runProgramInGuest` has no stdout
# channel at all, so every command costs a staging copy in, a run, and a copy back
# out. WinRM replaces that with one Invoke-Command call that returns real objects.
#
# The guest already runs the WinRM service and listens on 5985 -- what is missing is
# the inbound firewall rule (there are none) and, for a workgroup local admin, the
# unfiltered token. Both are set here.
#
#   powershell -ExecutionPolicy Bypass -File Enable-GuestWinRM.ps1
#
# The guest password comes from $env:VMLAB_PW; none is stored in this file.

[CmdletBinding()]
param(
  [string]$Vmrun      = 'D:\VMware\Workstation\vmrun.exe',
  [string]$Vmx        = 'D:\VMs\Win11-Lab\Win11-Lab.vmx',
  [string]$GuestUser  = 'lab',
  [string]$GuestPass  = $env:VMLAB_PW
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






$ErrorActionPreference = 'Stop'
if (-not $GuestPass) { throw 'VMLAB_PW is not set. Export it first: export VMLAB_PW=<password>' }

function Invoke-Vmrun { param([string[]]$Vs) (& $Vmrun @Vs 2>&1 | Out-String).Trim() }
function Step($m) { Write-Host "`n=== $m ===" -ForegroundColor Cyan }

$guestScript = @'
$o = 'C:\winrm-setup.txt'
Set-Content -Path $o -Value '' -Encoding utf8
function L($m) { $m | Out-File $o -Append -Encoding utf8 }

L '=== 1. elevation probe ==='
$id = [Security.Principal.WindowsIdentity]::GetCurrent()
$pr = New-Object Security.Principal.WindowsPrincipal($id)
L ('user: ' + $id.Name)
L ('IsElevated(admin role): ' + $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))
L '--- whoami /groups (admin + integrity) ---'
(whoami /groups) | Where-Object { $_ -match 'Administrators|Mandatory Label|管理员|强制标签' } | ForEach-Object { L $_ }

L ''
L '=== 2. try Enable-PSRemoting ==='
try {
  $r = Enable-PSRemoting -Force -SkipNetworkProfileCheck -ErrorAction Stop 2>&1 | Out-String
  L 'RESULT: ok'
  L $r
} catch {
  L 'RESULT: FAILED'
  L $_.Exception.Message
}

L ''
L '=== 3. try LocalAccountTokenFilterPolicy = 1 ==='
try {
  Set-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' `
    -Name 'LocalAccountTokenFilterPolicy' -Value 1 -Type DWord -ErrorAction Stop
  $v = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System').LocalAccountTokenFilterPolicy
  L ('RESULT: ok, value = ' + $v)
} catch {
  L 'RESULT: FAILED'
  L $_.Exception.Message
}

L ''
L '=== 4. post-state: firewall rules matching WinRM ==='
$fw = Get-NetFirewallRule -ErrorAction SilentlyContinue |
  Where-Object { $_.DisplayName -like '*WinRM*' -or $_.DisplayGroup -like '*Remote Management*' }
if ($fw) {
  $fw | Select-Object DisplayName,Enabled,Direction,Action,Profile | Format-Table -AutoSize | Out-String -Width 200 | ForEach-Object { L $_ }
} else { L '(still none)' }

L ''
L '=== 5. listener state ==='
(Get-NetTCPConnection -State Listen -LocalPort 5985 -ErrorAction SilentlyContinue |
  Select-Object LocalAddress,LocalPort | Format-Table -AutoSize | Out-String) | ForEach-Object { L $_ }

L '=== DONE ==='
'@

$localPs1 = Join-Path $env:TEMP 'guest-enable-winrm.ps1'
$guestPs1 = 'C:\enable-winrm.ps1'
Set-Content -Path $localPs1 -Value $guestScript -Encoding UTF8

Step 'staging guest script'
Invoke-Vmrun @('-gu', $GuestUser, '-gp', $GuestPass, 'copyFileFromHostToGuest', $Vmx, $localPs1, $guestPs1) | Write-Host

Step 'running it in the guest'
Invoke-Vmrun @('-gu', $GuestUser, '-gp', $GuestPass, 'runProgramInGuest', $Vmx,
  'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe',
  '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $guestPs1) | Write-Host

Start-Sleep -Seconds 20

Step 'harvesting report'
$hostOut = Join-Path $env:TEMP 'winrm-setup.txt'
Remove-Item $hostOut -ErrorAction SilentlyContinue
Invoke-Vmrun @('-gu', $GuestUser, '-gp', $GuestPass, 'copyFileFromGuestToHost', $Vmx, 'C:\winrm-setup.txt', $hostOut) | Write-Host

if (Test-Path $hostOut) {
  Write-Host ''
  Get-Content $hostOut -Encoding UTF8 | Write-Host
} else {
  Write-Warning 'harvest failed'
}
