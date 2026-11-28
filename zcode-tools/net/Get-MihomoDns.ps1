# Ask mihomo itself how it resolves a name -- the identical resolution the guest's DNS is
# hijacked into, because TUN's dns-hijack sends every query from the VM to this core.
#
#   .\Get-MihomoDns.ps1 -Name go.dev,www.gyan.dev
#   .\Get-MihomoDns.ps1 -Name go.dev -FlushCache      # clear DNS cache first
#
# The controller secret is read from the runtime config and used in-process; it is never
# printed. The HTTP goes over the live named pipe (the TCP controller is disabled).
[CmdletBinding()]
param(
    [string]$Name = 'go.dev,www.gyan.dev,github.com',
    [switch]$FlushCache,
    [switch]$Reload,
    [switch]$PatchDns,
    [switch]$PatchIface,
    [switch]$ClearIface,
    [switch]$ShowConfigs,
    [switch]$ShowGroups,
    [switch]$ShowConnections,
    [string]$ConnFilter = '',
    [string]$ProbeUrl = 'https://mirrors.aliyun.com/pypi/simple/',
    [string]$SetGroup = '',
    [string]$To = '',
    [string]$SetMode = ''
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
$Runtime = Join-Path $ConfDir 'clash-verge.yaml'

function Get-PipeName {
    try {
        $hit = [System.IO.Directory]::GetFiles('\\.\pipe\') | Where-Object { $_ -match 'verge-mihomo' }
        $names = @($hit | ForEach-Object { $_.Split('\')[-1] })
        if ($names.Count -gt 0) {
            $pref = $names | Where-Object { $_ -match 'production' }
            if ($pref) { return @($pref)[0] }
            return $names[0]
        }
    } catch { }
    return ''
}

function Get-SecretValue {
    if (-not (Test-Path -LiteralPath $Runtime)) { return '' }
    $line = (Select-String -LiteralPath $Runtime -Pattern '^\s*secret\s*:\s*(.+)$' |
             Select-Object -First 1).Line
    if ($line -match ':\s*(.+)$') { return $Matches[1].Trim().Trim("'", '"') }
    return ''
}

function Invoke-MihomoPipe {
    param([string]$Method, [string]$Path, [string]$Body = '')
    $name = Get-PipeName
    if (-not $name) { throw 'no verge-mihomo pipe found' }
    $pipe = New-Object System.IO.Pipes.NamedPipeClientStream('.', $name, [System.IO.Pipes.PipeDirection]::InOut)
    try {
        $pipe.Connect(2500)
        $head = "$Method $Path HTTP/1.1`r`nHost: localhost`r`nConnection: close`r`n"
        $secret = Get-SecretValue
        if ($secret) { $head += "Authorization: Bearer $secret`r`n" }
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
    } finally { $pipe.Dispose() }
}

function Unchunk-Body {
    # mihomo streams the larger API responses (e.g. /proxies) with Transfer-Encoding:
    # chunked, so the raw body carries "<hex size>\r\n<data>\r\n" framing that breaks JSON
    # parsing on the first hex digit.
    param([string]$Body)
    if (-not $Body) { return $Body }
    $sb = [System.Text.StringBuilder]::new()
    $pos = 0
    while ($pos -lt $Body.Length) {
        $eol = $Body.IndexOf("`r`n", $pos)
        if ($eol -lt 0) { break }
        $sizeHex = ($Body.Substring($pos, $eol - $pos) -split ';')[0].Trim()
        $size = 0
        if (-not [int]::TryParse($sizeHex, [System.Globalization.NumberStyles]::HexNumber,
                                [System.Globalization.CultureInfo]::InvariantCulture, [ref]$size)) { break }
        if ($size -le 0) { break }
        $start = $eol + 2
        $take = [Math]::Min($size, $Body.Length - $start)
        [void]$sb.Append($Body.Substring($start, $take))
        $pos = $start + $take + 2
    }
    return $sb.ToString()
}

function Split-Response {
    param([string]$Raw)
    $idx = $Raw.IndexOf("`r`n`r`n")
    if ($idx -lt 0) { return @{ Head = $Raw; Body = '' } }
    $head = $Raw.Substring(0, $idx)
    $body = $Raw.Substring($idx + 4)
    if ($head -match 'Transfer-Encoding:\s*chunked') { $body = Unchunk-Body $body }
    return @{ Head = $head; Body = $body }
}

if ($ClearIface) {
    # Undo an explicit interface binding: back to letting auto-detect-interface decide.
    $r = Split-Response (Invoke-MihomoPipe -Method 'PATCH' -Path '/configs' -Body '{"interface-name":""}')
    Write-Output ('clear interface-name -> ' + ($r.Head -split "`r`n")[0])
    if ($r.Body -and $r.Body.Trim()) { Write-Output ('  body: ' + $r.Body.Trim()) }
}

if ($PatchIface) {
    # Bind the outbound dialer to the interface that currently owns the default route.
    # The name is read from the system at run time and never written into this file, so
    # the script stays ASCII-only (a non-ASCII literal here would need a BOM to survive
    # Windows PowerShell reading it as GBK).
    $iface = (Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
              Where-Object { $_.InterfaceAlias -notmatch 'Meta' } |
              Sort-Object RouteMetric | Select-Object -First 1).InterfaceAlias
    Write-Output ("patch interface-name: detected default interface = '" + $iface + "'")
    if ($iface) {
        $json = (@{ 'interface-name' = $iface } | ConvertTo-Json -Compress)
        $r = Split-Response (Invoke-MihomoPipe -Method 'PATCH' -Path '/configs' -Body $json)
        Write-Output ('patch interface-name -> ' + ($r.Head -split "`r`n")[0])
        if ($r.Body -and $r.Body.Trim()) { Write-Output ('  body: ' + $r.Body.Trim()) }
    }
}

if ($PatchDns) {
    # Runtime-only change (mihomo keeps it in memory): drop the #proxy suffix from the
    # tld-!cn policy. The suffix names an outbound the profile does not define, so mihomo
    # treats it as an interface name and fails every lookup with "interface not found".
    $json = '{"dns":{"nameserver-policy":{"geosite:tld-!cn":["https://dns.google/dns-query","https://cloudflare-dns.com/dns-query"],"geosite:cn,private":["https://dns.alidns.com/dns-query"]}}}'
    $r = Split-Response (Invoke-MihomoPipe -Method 'PATCH' -Path '/configs' -Body $json)
    Write-Output ('patch PATCH /configs -> ' + ($r.Head -split "`r`n")[0])
    if ($r.Body -and $r.Body.Trim()) { Write-Output ('  body: ' + $r.Body.Trim()) }
}

if ($ShowConfigs) {
    $r = Split-Response (Invoke-MihomoPipe -Method 'GET' -Path '/configs')
    Write-Output ('GET /configs -> ' + ($r.Head -split "`r`n")[0])
    $body = $r.Body.Trim()
    foreach ($key in @('interface-name', 'dns', 'tun')) {
        $m = [regex]::Match($body, '"' + $key + '":')
        if ($m.Success) {
            $start = $m.Index
            $len = [Math]::Min(700, $body.Length - $start)
            Write-Output ('  ' + $body.Substring($start, $len))
        } else {
            Write-Output ('  ' + $key + ': (absent)')
        }
    }
}

if ($SetGroup -and $To) {
    # Point a policy group at a different member. The value is inserted as raw JSON, so a
    # caller can pass "\u661f\u8f68 StarTrail" instead of the literal Chinese name: an argv
    # hop through bash land arrives as mojibake, while JSON escapes survive as ASCII.
    # Putting the group back the way it was is the caller's job.
    $json = '{"name":"' + $To + '"}'
    $enc = [Uri]::EscapeDataString($SetGroup)
    $r = Split-Response (Invoke-MihomoPipe -Method 'PUT' -Path "/proxies/$enc" -Body $json)
    Write-Output ("set group $SetGroup -> $To : " + ($r.Head -split "`r`n")[0])
    if ($r.Body -and $r.Body.Trim()) { Write-Output ('  body: ' + $r.Body.Trim()) }
}

if ($ShowGroups) {
    # What each policy group currently points at. A "Domestic" group whose selection is a
    # proxy node sends CN destinations abroad -- which is how a CN-only mirror that resolves
    # to a proper 101.6.x.x address still answers 403.
    $r = Split-Response (Invoke-MihomoPipe -Method 'GET' -Path '/proxies')
    try {
        # Take the outermost braces: whatever framing survives the unchunking, the JSON
        # payload is what sits between the first '{' and the last '}'.
        $body = $r.Body
        $i0 = $body.IndexOf('{')
        $i1 = $body.LastIndexOf('}')
        if ($i0 -ge 0 -and $i1 -gt $i0) { $body = $body.Substring($i0, $i1 - $i0 + 1) }
        $obj = $body | ConvertFrom-Json
        foreach ($p in $obj.proxies.PSObject.Properties) {
            $v = $p.Value
            if ($v.type -in @('Selector', 'URLTest', 'Fallback', 'LoadBalance')) {
                Write-Output ('  {0,-30} [{1,-9}] -> {2}' -f $p.Name, $v.type, $v.now)
            }
        }
    } catch {
        Write-Output ('  parse failed: ' + $_.Exception.Message)
    }
}

if ($ShowConnections) {
    # Start a slow request so the connection is live, then ask the core which rule matched
    # and which outbound carried it. That is the only direct answer to "did this really
    # leave the country" -- the remote end's own error page cannot tell you.
    $probe = Start-Job -ScriptBlock {
        & curl.exe -s -o NUL -m 25 $using:ProbeUrl
    }
    Start-Sleep -Seconds 4
    $r = Split-Response (Invoke-MihomoPipe -Method 'GET' -Path '/connections')
    $body = $r.Body
    $i0 = $body.IndexOf('{'); $i1 = $body.LastIndexOf('}')
    if ($i0 -ge 0 -and $i1 -gt $i0) { $body = $body.Substring($i0, $i1 - $i0 + 1) }
    try {
        $obj = $body | ConvertFrom-Json
        $n = 0
        foreach ($c in $obj.connections) {
            # sniffing is off, so metadata.host is often empty and the destination has to be
            # read off destinationIP -- a domain filter silently matches nothing.
            # Not $host: that name is a read-only PowerShell builtin and assigning it throws.
            $dest = if ($c.metadata.host) { $c.metadata.host } else { $c.metadata.destinationIP }
            if ($ConnFilter -and $dest -notmatch $ConnFilter) { continue }
            $n++
            Write-Output ('  dest    : ' + $dest)
            Write-Output ('  destIP  : ' + $c.metadata.destinationIP)
            Write-Output ('  rule    : ' + $c.rule + ' ' + $c.rulePayload)
            Write-Output ('  chains  : ' + ($c.chains -join ' > '))
            if ($n -ge 20) { break }
        }
        if ($n -eq 0) { Write-Output '  (no live connection matched the filter)' }
    } catch {
        Write-Output ('  parse failed: ' + $_.Exception.Message)
    }
    Remove-Job $probe -Force -ErrorAction SilentlyContinue
}

if ($SetMode) {
    # Runtime mode switch. The profile ships "mode: rule" (58 RULE-SETs plus
    # GEOIP,CN,Domestic for direct and MATCH for the proxy fallback); the GUI had it on
    # global, which sends *domestic* hosts out through an overseas node -- that is what
    # broke baidu, taobao and the CERNET mirrors while overseas sites stayed fine.
    $json = '{"mode":"' + $SetMode + '"}'
    $r = Split-Response (Invoke-MihomoPipe -Method 'PATCH' -Path '/configs' -Body $json)
    Write-Output ('patch mode=' + $SetMode + ' -> ' + ($r.Head -split "`r`n")[0])
    if ($r.Body -and $r.Body.Trim()) { Write-Output ('  body: ' + $r.Body.Trim()) }
    $chk = Split-Response (Invoke-MihomoPipe -Method 'GET' -Path '/configs')
    $m = [regex]::Match($chk.Body, '"mode":"([^"]*)"')
    if ($m.Success) { Write-Output ('  mode now: ' + $m.Groups[1].Value) }
}

if ($Reload) {
    # PUT /configs re-reads the runtime config in place. mihomo refuses paths outside its
    # own directory / SAFE_PATHS, and it wants forward slashes -- the backslash form comes
    # back as a YAML/parse error that looks like the file is broken.
    $fwd = $Runtime -replace '\\', '/'
    $body = '{"path":"' + $fwd + '"}'
    $r = Split-Response (Invoke-MihomoPipe -Method 'PUT' -Path '/configs?force=true' -Body $body)
    $code = ($r.Head -split "`r`n")[0]
    Write-Output ('reload PUT /configs?force=true -> ' + $code)
    if ($r.Body -and $r.Body.Trim()) { Write-Output ('  body: ' + $r.Body.Trim()) }
}

$NameList = @($Name -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })

if ($FlushCache) {
    $r = Split-Response (Invoke-MihomoPipe -Method 'POST' -Path '/cache/dns/flush')
    Write-Output ('flush /cache/dns/flush -> ' + ($r.Head -split "`r`n")[0])
}

foreach ($n in $NameList) {
    $enc = [Uri]::EscapeDataString($n)
    $r = Split-Response (Invoke-MihomoPipe -Method 'GET' -Path "/dns/query?name=$enc&type=A")
    $status = ($r.Head -split "`r`n")[0]
    Write-Output ''
    Write-Output ("=== $n ===")
    Write-Output ("  http   : " + $status)
    if ($r.Body) {
        $body = $r.Body.Trim()
        if ($body.Length -gt 600) { $body = $body.Substring(0, 600) + ' ...' }
        Write-Output ("  body   : " + $body)
    } else {
        Write-Output '  body   : (empty)'
    }
}
