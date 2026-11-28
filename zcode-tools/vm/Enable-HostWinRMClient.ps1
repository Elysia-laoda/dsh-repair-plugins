
# Host-side half of the WinRM setup. MUST run elevated -- it starts a service and
# edits the machine-wide WSMan client config, both of which need administrator.
#
# It does the minimum and appends rather than overwrites, so an existing
# TrustedHosts list (other hosts, other labs) survives untouched.
#
#   Start-Process pwsh -Verb RunAs -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','<this file>' -Wait
#
# Result is logged to $env:TEMP\host-winrm-setup.log so a caller that cannot see
# the elevated console can still read what happened.

[CmdletBinding()]
param(
  [string]$TrustedHost = '192.168.192.128'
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






$log = Join-Path $env:TEMP 'host-winrm-setup.log'
Set-Content -Path $log -Value '' -Encoding utf8
# Not Tee-Object: it writes UTF-16, which reads back as mojibake for anything non-ASCII.
function L($m) { $m | Add-Content -Path $log -Encoding utf8; Write-Host $m }

L "=== host WinRM client setup, $(Get-Date -Format 'u') ==="
L ("elevated: " + ([Security.Principal.WindowsPrincipal]::new(
    [Security.Principal.WindowsIdentity]::GetCurrent()
  )).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))

L ''
L '--- 1. WinRM service ---'
try {
  Set-Service WinRM -StartupType Automatic -ErrorAction Stop
  if ((Get-Service WinRM).Status -ne 'Running') { Start-Service WinRM -ErrorAction Stop }
  $s = Get-Service WinRM
  L ("RESULT: ok, Status=$($s.Status) StartType=$($s.StartType)")
} catch { L ('RESULT: FAILED - ' + $_.Exception.Message) }

L ''
L '--- 2. TrustedHosts (append, never clobber) ---'
try {
  $cur = ''
  try { $cur = (Get-Item WSMan:\localhost\Client\TrustedHosts -ErrorAction Stop).Value } catch { }
  L ("before: [" + $cur + "]")

  $list = @()
  if (-not [string]::IsNullOrWhiteSpace($cur)) {
    $list = $cur.Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ }
  }
  if ($list -contains $TrustedHost) {
    L ("RESULT: already present, no change")
  } else {
    $new = (@($list) + $TrustedHost) -join ','
    Set-Item WSMan:\localhost\Client\TrustedHosts -Value $new -Force -ErrorAction Stop
    L ("RESULT: ok -> [" + (Get-Item WSMan:\localhost\Client\TrustedHosts).Value + "]")
  }
} catch { L ('RESULT: FAILED - ' + $_.Exception.Message) }

L ''
L '--- 3. verify ---'
try {
  $v = (Get-Item WSMan:\localhost\Client\TrustedHosts -ErrorAction Stop).Value
  L ("TrustedHosts = " + $v)
} catch { L 'TrustedHosts unreadable' }
Get-Service WinRM | Select-Object Name,Status,StartType | Format-Table -AutoSize | Out-String | ForEach-Object { L $_ }

L '=== DONE ==='
