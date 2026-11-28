# Ensure-Proxy.ps1 - check whether the VPN (Clash Verge, TUN mode) is up, and turn it on.
#
# ENCODING RULE: this file is ASCII-only on purpose. PowerShell 5.1 reads a BOM-less
# script as ANSI (GBK here), so Chinese text in a .ps1 turns into a parse error before
# anything runs. Chinese notes live in the README and in memory instead.
#
# Why this script exists: the machine sits behind Clash Verge in TUN mode. Downloads
# from github.com / huggingface.co run at ~8 MB/s with it up and ~10 KB/s (or fail
# outright) with it down. Anything reaching outside should check first rather than
# waiting for a timeout to explain the problem.
#
# Two independent judgements, because neither alone is trustworthy:
#   1. shape  - a TUN adapter (Mihomo / wintun) exists and is Up        (instant, can lie)
#   2. effect - a real download from github.com actually goes fast      (ground truth)
#
# Turning it on goes through the mihomo control API - but note that here the HTTP
# controller is NOT on a TCP port, it is a NAMED PIPE, so the request is HTTP written
# down a pipe instead of a socket.
#
#   .\Ensure-Proxy.ps1           # report only
#   .\Ensure-Proxy.ps1 -Test     # report + validate the pipe with a no-op (no state change)
#   .\Ensure-Proxy.ps1 -On       # turn TUN on if off, then verify
#   .\Ensure-Proxy.ps1 -Off      # turn TUN off (normally the user does this by hand)

param(
    [switch]$On,
    [switch]$Off,
    [switch]$Cycle,       # off, verify, on, verify - one run, so the offline window is as
                          # short as possible (no human/tool latency in between)
    [switch]$Test,
    # The threshold separates two regimes, not two bandwidths: with the VPN down the same
    # URL crawls at ~10 KB/s or stalls; with it up we measured 400~2300 KB/s. Anything in
    # the hundreds is plenty for a model download, so the bar sits low on purpose - a high
    # bar only makes the check flap, because a fresh connection spends much of a short
    # probe window on TCP+TLS handshakes (measured: the same URL scored 2265, 861 and 405
    # KB/s in three consecutive runs).
    [int]$MinSpeedKBps = 300,
    [double]$ProbeSeconds = 3.0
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
$ConfDir = Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev'
$CoreConf = Join-Path $ConfDir 'config.yaml'
$ProbeUrl = 'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-whisper-tiny.en.tar.bz2'

function Get-PipeCandidates {
    try {
        $all = [System.IO.Directory]::GetFiles('\\.\pipe\')
        $hit = $all | Where-Object { $_ -match 'verge-mihomo' }
        # take the last path segment; doing this with a regex on backslashes is asking for
        # trouble (it silently matched the wrong thing once)
        return @($hit | ForEach-Object { $_.Split('\')[-1] })
    }
    catch { return @() }
}

function Get-PipeName {
    # Enumerate live pipes instead of trusting config.yaml.
    # Measured trap: config.yaml said "...-sidecar-release-<hash>" while the pipe that
    # actually exists is "...-production-<hash>" - one word different, and connecting to
    # the stale name just times out with no hint why.
    $cands = Get-PipeCandidates
    if ($cands.Count -gt 0) {
        $pref = $cands | Where-Object { $_ -match 'production' }
        if ($pref) { return @($pref)[0] }
        return $cands[0]
    }
    if (-not (Test-Path -LiteralPath $CoreConf)) { return '' }
    $line = (Select-String -LiteralPath $CoreConf -Pattern 'external-controller-pipe:' |
             Select-Object -First 1).Line
    if ($line -match 'pipe\\(.+)$') { return $Matches[1].Trim() }
    return ''
}

function Invoke-MihomoPipe {
    # Send one HTTP request down the mihomo named pipe and return the raw response text.
    param([string]$Method, [string]$Path, [string]$Body = '')
    $name = Get-PipeName
    if (-not $name) { throw 'no external-controller-pipe found in config.yaml' }
    $pipe = New-Object System.IO.Pipes.NamedPipeClientStream('.', $name, [System.IO.Pipes.PipeDirection]::InOut)
    try {
        $pipe.Connect(2500)
        $head = "$Method $Path HTTP/1.1`r`nHost: localhost`r`nConnection: close`r`n"
        if ($Body) {
            $bytes = [Text.Encoding]::UTF8.GetBytes($Body)
            $head += "Content-Type: application/json`r`nContent-Length: $($bytes.Length)`r`n"
        }
        $head += "`r`n"
        $req = [Text.Encoding]::ASCII.GetBytes($head + $Body)
        $pipe.Write($req, 0, $req.Length)
        $pipe.Flush()
        $reader = New-Object System.IO.StreamReader($pipe)
        return $reader.ReadToEnd()
    }
    finally { $pipe.Dispose() }
}

function Get-TunAdapter {
    Get-NetAdapter -ErrorAction SilentlyContinue |
        Where-Object { $_.InterfaceDescription -match 'Mihomo|wintun|clash|Meta Tunnel' } |
        Select-Object -First 1
}

function Get-RealSpeedKBps {
    # Actually download for a moment; let the byte count speak.
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $bytes = 0
    try {
        $req = [Net.HttpWebRequest]::Create($ProbeUrl)
        $req.Timeout = [int]($ProbeSeconds * 1000)
        $req.ReadWriteTimeout = [int]($ProbeSeconds * 1000)
        $resp = $req.GetResponse()
        $stream = $resp.GetResponseStream()
        $buf = New-Object byte[] 65536
        while ($sw.Elapsed.TotalSeconds -lt $ProbeSeconds) {
            $n = $stream.Read($buf, 0, $buf.Length)
            if ($n -le 0) { break }
            $bytes += $n
        }
        $stream.Dispose(); $resp.Dispose()
    }
    catch {
        # A timeout midway still counts as "this many bytes arrived" - partial failure is data.
    }
    $sw.Stop()
    if ($sw.Elapsed.TotalSeconds -le 0) { return 0 }
    return [math]::Round(($bytes / 1024) / $sw.Elapsed.TotalSeconds, 0)
}

function Get-Status {
    $ad = Get-TunAdapter
    $shape = [bool]($ad -and $ad.Status -eq 'Up')
    $speed = Get-RealSpeedKBps
    # One failed probe is not evidence: the same URL scored 1666, 4356 and 0 KB/s in three
    # consecutive runs against a VPN that never changed. Retry only when the first try
    # fails, so the healthy path stays fast.
    $attempts = 1
    if ($speed -lt $MinSpeedKBps) {
        Start-Sleep -Milliseconds 400
        $speed = [math]::Max($speed, (Get-RealSpeedKBps))
        $attempts = 2
    }
    $effect = [bool]($speed -ge $MinSpeedKBps)
    $verdict = 'unclear'
    if ($shape -and $effect) { $verdict = 'on' }
    elseif (-not $shape -and -not $effect) { $verdict = 'off' }
    elseif ($shape -and -not $effect) { $verdict = 'adapter up but traffic not flowing' }
    [ordered]@{
        adapter    = if ($ad) { "$($ad.Name) [$($ad.Status)]" } else { '(none)' }
        shape_up   = $shape
        speed_kbps = $speed
        attempts   = $attempts
        effect_ok  = $effect
        verdict    = $verdict
        pipe       = Get-PipeName
    }
}

function Show-Status($st) {
    Write-Output ("TUN adapter : " + $st.adapter)
    Write-Output ("shape check : " + $(if ($st.shape_up) { 'Up' } else { 'absent/down' }))
    Write-Output ("speed check : $($st.speed_kbps) KB/s (threshold $MinSpeedKBps) -> " +
                  $(if ($st.effect_ok) { 'reachable' } else { 'NOT reachable' }))
    Write-Output ("verdict     : " + $st.verdict)
    Write-Output ("control pipe: " + $(if ($st.pipe) { $st.pipe } else { '(not found)' }))
}

$before = Get-Status
if (-not $On -and -not $Off -and -not $Test -and -not $Cycle) {
    Show-Status $before
    exit 0
}

if ($Cycle) {
    # Full round trip, in one process, to prove -On actually recovers a VPN that was off.
    # Kept inside a single run so the offline window is a few seconds with nothing else
    # waiting on the network in between.
    Write-Output '=== cycle: before ==='
    Show-Status $before
    $mid = $null
    foreach ($step in @(@{ want = $false; label = 'off' }, @{ want = $true; label = 'on' })) {
        Write-Output "=== PATCH tun.enable=$($step.want) ==="
        try {
            $body = '{"tun":{"enable":' + $(if ($step.want) { 'true' } else { 'false' }) + '}}'
            $resp = Invoke-MihomoPipe -Method 'PATCH' -Path '/configs' -Body $body
            Write-Output ("  response: " + (($resp -split "`r`n")[0]))
        }
        catch {
            Write-Output ("  failed: " + $_.Exception.Message)
            exit 2
        }
        Start-Sleep -Seconds 2
        $st = Get-Status
        Show-Status $st
        if ($step.label -eq 'off') { $mid = $st }
        else { $final = $st }
    }
    Write-Output '=== cycle verdict ==='
    Write-Output ("  off state : verdict=" + $mid.verdict + " speed=" + $mid.speed_kbps + " KB/s")
    Write-Output ("  on  state : verdict=" + $final.verdict + " speed=" + $final.speed_kbps + " KB/s")
    if ($mid.verdict -eq 'off' -and $final.verdict -eq 'on') {
        Write-Output '  ROUND TRIP OK: the switch is real in both directions.'
        exit 0
    }
    Write-Output '  ROUND TRIP INCONCLUSIVE: see the states above.'
    exit 3
}

if ($Test) {
    Show-Status $before
    Write-Output ("pipe candidates : " + ((Get-PipeCandidates) -join ' | '))
    Write-Output '--- pipe probe (read-only: GET /version and /configs) ---'
    try {
        $resp = Invoke-MihomoPipe -Method 'GET' -Path '/version'
        $parts = $resp -split "`r`n`r`n", 2
        Write-Output ("  /version -> " + (($parts[0] -split "`r`n")[0]) + ' ' +
                      ($(if ($parts.Count -gt 1) { $parts[1] } else { '' }).Trim()))
    }
    catch { Write-Output ("  /version failed: " + $_.Exception.Message) }
    try {
        $resp = Invoke-MihomoPipe -Method 'GET' -Path '/configs'
        $parts = $resp -split "`r`n`r`n", 2
        $body = $(if ($parts.Count -gt 1) { $parts[1] } else { '' })
        $obj = $body | ConvertFrom-Json
        Write-Output ("  /configs -> mode=" + $obj.mode + " tun.enable=" + $obj.tun.enable +
                      " mixed-port=" + $obj.'mixed-port')
    }
    catch { Write-Output ("  /configs failed: " + $_.Exception.Message) }
    Write-Output '--- write path (no-op: PATCH tun to its current value) ---'
    try {
        $resp = Invoke-MihomoPipe -Method 'GET' -Path '/configs'
        $cur = (($resp -split "`r`n`r`n", 2)[1] | ConvertFrom-Json).tun.enable
        $body = '{"tun":{"enable":' + $(if ($cur) { 'true' } else { 'false' }) + '}}'
        $r2 = Invoke-MihomoPipe -Method 'PATCH' -Path '/configs' -Body $body
        Write-Output ("  PATCH(tun.enable=$cur) -> " + (($r2 -split "`r`n")[0]) + '  (write path works)')
    }
    catch { Write-Output ("  PATCH failed: " + $_.Exception.Message) }
    exit 0
}

$target = [bool]$On
Write-Output "--- switching TUN to $target ---"
try {
    $body = '{"tun":{"enable":' + $(if ($target) { 'true' } else { 'false' }) + '}}'
    $resp = Invoke-MihomoPipe -Method 'PATCH' -Path '/configs' -Body $body
    Write-Output ("PATCH response: " + (($resp -split "`r`n")[0]))
}
catch {
    Write-Output ("switch failed : " + $_.Exception.Message)
    Write-Output 'The programmatic channel is unavailable - toggle TUN by hand in Clash Verge.'
    exit 2
}

Start-Sleep -Seconds 2
$after = Get-Status
Write-Output '--- after switch ---'
Show-Status $after
if ($On -and -not $after.effect_ok) {
    Write-Output 'WARNING: shape switched but the outside is still unreachable - give it a few'
    Write-Output '         seconds, or the selected proxy node itself is down.'
    exit 3
}
exit 0
