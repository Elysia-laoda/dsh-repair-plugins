<#
.SYNOPSIS
  Run a bash script inside the arch-vm guest and bring its output back.

.DESCRIPTION
  vmrun's runScriptInGuest does not relay the script's stdout, so the script is
  copied into the guest with copyFileToGuest, executed with stdout+stderr
  redirected to a temp file, and that file is copied back and printed.
  Guest password comes from the VMLAB_PW environment variable (never hard-code it,
  and never commit a real one). Note the
  copyFileToGuest target is unique per run because Vix refuses to overwrite.

.EXAMPLE
  powershell -NoProfile -File Invoke-GuestBash.ps1 -Path .\probe-ime.bash
  powershell -NoProfile -File Invoke-GuestBash.ps1 -Path .\fix.bash -GuestUser syks
#>
param(
    [Parameter(Mandatory = $true)][string]$Path,
    [string]$GuestUser = 'root',
    [switch]$Quiet,
    [int]$TimeoutSec = 240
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

$Vmrun = 'D:\VMware\Workstation\vmrun.exe'
$Vmx   = 'D:\VMs\arch-vm\arch-vm.vmx'
# 口令不写进脚本：设置环境变量 VMLAB_PW（或改成本机凭据读取）。
$Pw    = if ($env:VMLAB_PW) { $env:VMLAB_PW } else { throw 'VMLAB_PW 未设置：guest 口令必须从环境变量传入' }

if (-not (Test-Path -LiteralPath $Path)) { throw "script not found: $Path" }
$stamp     = Get-Date -Format 'yyyyMMdd-HHmmss'
$guestIn   = "/tmp/zcode-probe-$stamp.bash"
$guestOut  = "/tmp/zcode-probe-$stamp.out"
$localOut  = Join-Path $env:TEMP "zcode-probe-$stamp.out"

$r1 = & $Vmrun -T ws -gu $GuestUser -gp $Pw copyFileFromHostToGuest $Vmx $Path $guestIn 2>&1
if ($LASTEXITCODE -ne 0) { Write-Output "copy-in failed (rc=$LASTEXITCODE): $r1" }
$runner = "bash $guestIn > $guestOut 2>&1; echo rc=`$? >> $guestOut"
$r2 = & $Vmrun -T ws -gu $GuestUser -gp $Pw runScriptInGuest $Vmx /bin/bash $runner 2>&1
if ($LASTEXITCODE -ne 0) { Write-Output "run failed (rc=$LASTEXITCODE): $r2" }
# Long-running guest scripts finish after the copy-back, so poll for the
# trailing "rc=" line the runner appends, up to -TimeoutSec.
$deadline = (Get-Date).AddSeconds($TimeoutSec)
do {
    Start-Sleep -Seconds 2
    & $Vmrun -T ws -gu $GuestUser -gp $Pw copyFileFromGuestToHost $Vmx $guestOut $localOut 2>&1 | Out-Null
    if (Test-Path -LiteralPath $localOut) {
        $tail = Get-Content -LiteralPath $localOut -Tail 3 -ErrorAction SilentlyContinue | Out-String
        if ($tail -match 'rc=\d+') { break }
    }
} while ((Get-Date) -lt $deadline)
$r3 = $true

if (-not $Quiet) { Write-Output "--- guest output ($guestOut) ---" }
Get-Content -LiteralPath $localOut -Encoding utf8
if (-not $Quiet) { Write-Output "--- end ($localOut) ---" }
