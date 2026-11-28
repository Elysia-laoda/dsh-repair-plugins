# Run a command in the Win11-Lab guest and get its stdout/stderr/exit code back.
#
#   .\Guest.ps1 -Command 'Get-Service WinRM | Select Name,Status'
#   .\Guest.ps1 -Command 'whoami' -ForceVmrun
#   .\Guest.ps1 -PutLocal .\a.ps1 -PutGuest C:\a.ps1
#   .\Guest.ps1 -GetGuest C:\out.txt -GetLocal .\out.txt
#   .\Guest.ps1 -SaveCredential          # once, then stop passing a password
#   .\Guest.ps1 -Command '...' -NoPwsh   # keep the guest's Windows PowerShell 5.1
#
# Two transports, picked automatically:
#
#   WinRM   -- one round trip, real objects in and out, reusable sessions. Needs the
#              host WinRM service running and this VM in WSMan TrustedHosts (see
#              Enable-HostWinRMClient.ps1). Preferred.
#   vmrun   -- always available wherever VMware Tools is running, and still works when
#              the guest's network stack is broken. But VixVM has no stdout channel at
#              all, so this path stages a script in, redirects its output to a file, and
#              copies that file back -- several VIX calls plus a settle delay per
#              command. Force it with -ForceVmrun.
#
# The command text always crosses the boundary base64-encoded. Quoting it through
# vmrun's argv or through a generated here-string is unreliable: PowerShell expands
# `$` and backticks in the wrong process and the failure is silent. Base64 has no
# metacharacters, so the guest decodes exactly what was sent.
#
# Password source, in order: -GuestPass, $env:VMLAB_PW, the DPAPI file written by
# -SaveCredential. No credential is stored in this file.

[CmdletBinding(DefaultParameterSetName = 'Run')]
param(
  [Parameter(ParameterSetName = 'Run', Position = 0, Mandatory)]
  [string]$Command,

  [Parameter(ParameterSetName = 'Put', Mandatory)][string]$PutLocal,
  [Parameter(ParameterSetName = 'Put', Mandatory)][string]$PutGuest,

  [Parameter(ParameterSetName = 'Get', Mandatory)][string]$GetGuest,
  [Parameter(ParameterSetName = 'Get', Mandatory)][string]$GetLocal,

  [string]$Vmrun      = 'D:\VMware\Workstation\vmrun.exe',
  [string]$Vmx        = 'D:\VMs\Win11-Lab\Win11-Lab.vmx',
  [string]$GuestIP    = '192.168.192.128',
  [string]$GuestUser  = 'lab',
  [string]$GuestPass  = $env:VMLAB_PW,
  [switch]$ForceVmrun,
  [switch]$Pwsh,                       # accepted but redundant: PowerShell 7 is now the default
  [switch]$NoPwsh,                     # keep the guest's own Windows PowerShell 5.1
  [string]$PwshExe    = 'pwsh',
  [Parameter(ParameterSetName = 'SaveCred', Mandatory)][switch]$SaveCredential,
  [int]$TimeoutSec    = 180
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
$CredFile = Join-Path $env:USERPROFILE '.vm-lab-cred.xml'

function Get-GuestCredential {
  if ($GuestPass) {
    return New-Object System.Management.Automation.PSCredential(
      $GuestUser, (ConvertTo-SecureString $GuestPass -AsPlainText -Force))
  }
  if (Test-Path $CredFile) { return Import-Clixml $CredFile }  # DPAPI, user-scoped
  throw 'No guest password. Set $env:VMLAB_PW, pass -GuestPass, or run -SaveCredential once.'
}

if ($SaveCredential) {
  if (-not $GuestPass) { throw '-SaveCredential needs $env:VMLAB_PW or -GuestPass.' }
  Get-GuestCredential | Export-Clixml -Path $CredFile
  Write-Host "Saved DPAPI credential -> $CredFile"
  return
}

$cred = Get-GuestCredential
$pw   = $cred.GetNetworkCredential().Password

function B64 { param([string]$s) [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($s)) }
function VmrunRaw { param([string[]]$Vs) (& $Vmrun @Vs 2>&1 | Out-String).Trim() }
function VmrunGuest { param([string[]]$Vs) VmrunRaw (@('-gu', $GuestUser, '-gp', $pw) + $Vs) }

# Commands run under PowerShell 7 inside the guest by default. Wrapping the command text, not
# changing transports: the inner base64 is UTF-16LE, which both engines' -EncodedCommand
# accept, and the outer blob is the one the transports already carry. `pwsh` resolves through
# PATH (Store alias) and was verified working in this guest's network-logon session.
#
# Two things this buys, both measured in the guest: `>` writes UTF-8 instead of UTF-16LE, and
# an argument with an embedded double quote survives the trip to a native exe -- under 5.1
# `bash -lc 'echo "ab:  "; echo END'` reaches bash truncated at the first quote.
#
# The trailing `exit $LASTEXITCODE` keeps exit-code reporting honest: without it the wrapper
# returns pwsh's own 0 and a failed command reads as success. Guarded because $LASTEXITCODE is
# $null when the payload never ran a native exe -- same as the unwrapped path, where the caller
# reads the $LASTEXITCODE the payload left behind, $null included.
#
# -NoPwsh is for the PS5-only modules and for anything written against the old engine.
if (-not $NoPwsh) {
  $inner = $Command + "`nif (`$null -ne `$LASTEXITCODE) { exit `$LASTEXITCODE }"
  $Command = 'if (-not (Get-Command ' + $PwshExe + ' -ErrorAction SilentlyContinue)) { throw "' +
             $PwshExe + ' not found in the guest; pass -NoPwsh for Windows PowerShell 5.1" }; ' +
             '& ' + $PwshExe + ' -NoProfile -ExecutionPolicy Bypass -EncodedCommand ' + (B64 $inner)
}

# Guest-side preamble, shared by both transports.
$guestPreamble = {
  param($b64)
  $ErrorActionPreference = 'Continue'
  try {
    $text = [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($b64))
    $out  = & ([scriptblock]::Create($text)) 2>&1 | Out-String
    $code = $LASTEXITCODE
  } catch {
    $out  = $_.Exception.Message
    $code = -1
  }
  [pscustomobject]@{ Output = $out; ExitCode = $code }
}

function Invoke-ViaWinRm {
  $r = Invoke-Command -ComputerName $GuestIP -Credential $cred -Authentication Negotiate `
         -ErrorAction Stop -ScriptBlock $guestPreamble -ArgumentList (B64 $Command)
  if ($r.Output) { Write-Host $r.Output.TrimEnd() }
  # $LASTEXITCODE comes back $null when nothing ran a native exe; don't report that as 0.
  if ($null -ne $r.ExitCode -and $r.ExitCode -ne 0) { Write-Host "[exit=$($r.ExitCode)]" }
}

function Invoke-ViaVmrun {
  # Staged under the guest's Windows\Temp, not the drive root: those two files used to be
  # recreated at C:\ on every vmrun-fallback call, which left permanent litter behind and
  # could not be written by a non-elevated process anyway.
  $marker  = 'C:\Windows\Temp\__guest_out.txt'
  $gs      = 'C:\Windows\Temp\__guest_run.ps1'
  $ls      = Join-Path $env:TEMP 'guest-run.ps1'

  # Only the base64 blob is interpolated into this template -- no user text.
  $wrapper = @"
`$ErrorActionPreference = 'Continue'
`$b64 = '$((B64 $Command))'
try {
  `$text = [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String(`$b64))
  `$out  = & ([scriptblock]::Create(`$text)) 2>&1 | Out-String
  `$code = `$LASTEXITCODE
} catch {
  `$out  = `$_.Exception.Message
  `$code = -1
}
`$suffix = ''
if (`$null -ne `$code -and `$code -ne 0) { `$suffix = "``n[exit=`$code]" }
Set-Content -Path '$marker' -Value (`$out + `$suffix) -Encoding utf8
"@

  Set-Content -Path $ls -Value $wrapper -Encoding UTF8
  VmrunGuest @('copyFileFromHostToGuest', $Vmx, $ls, $gs) | Out-Null
  VmrunGuest @('runProgramInGuest', $Vmx,
    'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe',
    '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $gs) | Out-Null

  $ho = Join-Path $env:TEMP 'guest-out.txt'
  $deadline = (Get-Date).AddSeconds($TimeoutSec)
  while ($true) {
    Start-Sleep -Seconds 2
    Remove-Item $ho -ErrorAction SilentlyContinue
    VmrunGuest @('copyFileFromGuestToHost', $Vmx, $marker, $ho) | Out-Null
    if (Test-Path $ho) { break }
    if ((Get-Date) -ge $deadline) {
      Write-Warning "vmrun path: no output from guest within ${TimeoutSec}s"
      return
    }
  }
  Get-Content $ho -Encoding UTF8 | Write-Host
}

function Use-WinRm { return (-not $ForceVmrun) }

switch ($PSCmdlet.ParameterSetName) {
  'Put' {
    if (Use-WinRm) {
      $s = New-PSSession -ComputerName $GuestIP -Credential $cred -Authentication Negotiate
      try   { Copy-Item -ToSession $s -Path $PutLocal -Destination $PutGuest -Force }
      finally { Remove-PSSession $s }
    } else {
      VmrunGuest @('copyFileFromHostToGuest', $Vmx, $PutLocal, $PutGuest) | Write-Host
    }
    Write-Host "put $PutLocal -> guest:$PutGuest"
  }
  'Get' {
    if (Use-WinRm) {
      $s = New-PSSession -ComputerName $GuestIP -Credential $cred -Authentication Negotiate
      try   { Copy-Item -FromSession $s -Path $GetGuest -Destination $GetLocal -Force }
      finally { Remove-PSSession $s }
    } else {
      VmrunGuest @('copyFileFromGuestToHost', $Vmx, $GetGuest, $GetLocal) | Write-Host
    }
    Write-Host "got guest:$GetGuest -> $GetLocal"
  }
  'Run' {
    if (Use-WinRm) {
      try { Invoke-ViaWinRm; break }
      catch { Write-Warning ("WinRM unavailable, falling back to vmrun: " + $_.Exception.Message) }
    }
    Invoke-ViaVmrun
  }
}
