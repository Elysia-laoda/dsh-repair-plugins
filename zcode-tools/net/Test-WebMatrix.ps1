# Probe a broad set of public hostnames from this machine: DNS resolution first, then a
# real HTTPS request. Prints only the failures plus a summary, so the output stays short
# enough to read. ASCII output on purpose -- console code pages turn anything else into
# mojibake the moment the caller captures it.
[CmdletBinding()]
param(
    [int]$TimeoutSec = 10,
    [int]$Throttle = 12,
    [switch]$IncludeOk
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


$domains = @(
    # --- the names reported as broken ---
    'www.7-zip.org', '7-zip.org', 'aka.ms'

    # --- Microsoft (short links, updates, downloads) ---
    'www.microsoft.com', 'download.microsoft.com', 'update.microsoft.com',
    'catalog.update.microsoft.com', 'go.microsoft.com', 'learn.microsoft.com',
    'dotnet.microsoft.com', 'visualstudio.microsoft.com', 'nuget.org',
    'api.nuget.org', 'support.microsoft.com', 'login.microsoftonline.com',
    'www.office.com', 'vscode.download.prss.microsoft.com'

    # --- developer infrastructure ---
    'github.com', 'api.github.com', 'codeload.github.com', 'objects.githubusercontent.com',
    'raw.githubusercontent.com', 'gitlab.com', 'bitbucket.org',
    'registry.npmjs.org', 'www.npmjs.com', 'registry.yarnpkg.com',
    'pypi.org', 'files.pythonhosted.org', 'conda.anaconda.org', 'repo.anaconda.com',
    'proxy.golang.org', 'sum.golang.org', 'pkg.go.dev', 'go.dev',
    'crates.io', 'static.crates.io', 'rustup.rs', 'static.rust-lang.org',
    'repo1.maven.org', 'services.gradle.org', 'plugins.gradle.org',
    'nodejs.org', 'deb.nodesource.com', 'dl.google.com', 'maven.google.com',
    'developer.android.com', 'api.adoptium.net', 'cdn.azul.com',
    'hub.docker.com', 'registry-1.docker.io', 'auth.docker.io', 'ghcr.io', 'quay.io',
    'dl.k8s.io', 'get.helm.sh', 'k8s.io'
    # --- OS / distro mirrors ---
    'archive.ubuntu.com', 'security.ubuntu.com', 'deb.debian.org',
    'dl-cdn.alpinelinux.org', 'mirror.archlinux.org', 'dl.fedoraproject.org',
    'mirrors.aliyun.com', 'mirrors.tuna.tsinghua.edu.cn', 'mirrors.ustc.edu.cn',
    'mirror.nju.edu.cn', 'mirrors.cloud.tencent.com'
    # --- software sites ---
    'www.win-rar.com', 'www.videolan.org', 'ffmpeg.org', 'www.gyan.dev',
    'obsproject.com', 'notepad-plus-plus.org', 'git-scm.com', 'tortoisegit.org',
    'winscp.net', 'filezilla-project.org', 'www.putty.org', 'mobaxterm.mobatek.net',
    'www.sublimetext.com', 'code.visualstudio.com', 'update.code.visualstudio.com',
    'sourceforge.net', 'downloads.sourceforge.net', 'www.jetbrains.com',
    'download.jetbrains.com', 'www.charlesproxy.com', 'www.wireshark.org',
    'nmap.org', 'www.telerik.com', 'www.docker.com', 'www.virtualbox.org',
    'download.virtualbox.org', 'www.vmware.com', 'developer.hashicorp.com',
    'releases.hashicorp.com', 'www.python.org', 'docs.python.org'
    # --- CDN / browser infra ---
    'www.cloudflare.com', 'cdnjs.cloudflare.com', 'cdn.jsdelivr.net', 'unpkg.com',
    'www.fastly.com', 'developer.mozilla.org', 'cdn.mozilla.net', 'www.mozilla.org',
    'cdn.jsdelivr.net', 'fonts.googleapis.com', 'fonts.gstatic.com', 'ajax.googleapis.com'
    # --- AI / APIs ---
    'api.openai.com', 'openai.com', 'api.anthropic.com', 'www.anthropic.com', 'claude.ai',
    'api.deepseek.com', 'www.deepseek.com', 'huggingface.co', 'ollama.com',
    'generativelanguage.googleapis.com'
    # --- TLD representatives (.dev/.io/.ms/.app/... ) ---
    'vitejs.dev', 'web.dev', 'angular.io', 'socket.io', 'ionic.io', 'npm.io',
    'bit.ly', 'about.me', 'www.twitch.tv', 'www.bbc.co.uk', 'www.spiegel.de',
    'www.yahoo.co.jp', 'www.lemonde.fr', 'www.yandex.ru', 'www.globo.com',
    'www.abc.net.au', 'www.cbc.ca', 'www.nu.nl', 'www.svt.se', 'www.swisscom.ch',
    'www.corriere.it', 'www.naver.com', 'www.pchome.com.tw', 'www.hk01.com',
    'www.straitstimes.com', 'zoom.us', 'slack.com', 'discord.com', 'www.notion.so',
    'vercel.com', 'www.netlify.com', 'render.com', 'railway.app', 'fly.io',
    'supabase.com', 'firebase.google.com', 'console.cloud.google.com',
    'portal.aws.amazon.com', 'aws.amazon.com', 's3.amazonaws.com', 'cloudflare.com',
    # --- general sites ---
    'archive.org', 'web.archive.org', 'en.wikipedia.org', 'www.wikipedia.org',
    'stackoverflow.com', 'superuser.com', 'news.ycombinator.com', 'dev.to',
    'www.reddit.com', 'medium.com', 'www.baidu.com', 'www.qq.com', 'www.163.com',
    'www.taobao.com', 'www.zhihu.com', 'www.bilibili.com', 'www.aliyun.com'
)

Write-Output ('whoami   : ' + [Environment]::UserName + ' @ ' + $env:COMPUTERNAME)
Write-Output ('domains  : ' + $domains.Count)
Write-Output ''

$sw = [Diagnostics.Stopwatch]::StartNew()

$rows = $domains | ForEach-Object -Parallel {
    $d = $_
    $dnsInfo = ''
    $ips = @()
    try {
        $ips = @(Resolve-DnsName -Name $d -Type A -ErrorAction Stop |
                 Where-Object { $_.IPAddress } | Select-Object -ExpandProperty IPAddress)
        $dnsInfo = if ($ips.Count) { 'ok' } else { 'NO-A-RECORD' }
    } catch {
        $dnsInfo = 'DNS-FAIL'
    }

    $httpInfo = '-'
    if ($ips.Count) {
        $client = $null
        try {
            $client = [System.Net.Http.HttpClient]::new()
            $client.Timeout = [TimeSpan]::FromSeconds($using:TimeoutSec)
            $client.DefaultRequestHeaders.UserAgent.ParseAdd('Mozilla/5.0 (probe)')
            $resp = $client.GetAsync("https://$d", [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()
            $httpInfo = [string][int]$resp.StatusCode
        } catch {
            $msg = $_.Exception.Message
            if ($_.Exception.InnerException) { $msg = $_.Exception.InnerException.Message }
            if ($msg.Length -gt 70) { $msg = $msg.Substring(0, 70) }
            $httpInfo = 'ERR ' + $msg
        } finally {
            if ($client) { $client.Dispose() }
        }
    }

    [pscustomobject]@{ Domain = $d; DNS = $dnsInfo; HTTP = $httpInfo }
} -ThrottleLimit $Throttle

$sw.Stop()

$bad = @($rows | Where-Object { $_.HTTP -notmatch '^\d+$' })
$good = @($rows | Where-Object { $_.HTTP -match '^\d+$' })

Write-Output ("elapsed  : {0:n0} s" -f $sw.Elapsed.TotalSeconds)
Write-Output ("total    : {0}   reachable: {1}   failing: {2}" -f $rows.Count, $good.Count, $bad.Count)
Write-Output ''

Write-Output '=== DNS failures ==='
$dnsBad = @($rows | Where-Object { $_.DNS -ne 'ok' })
if ($dnsBad.Count -eq 0) { Write-Output '  (none)' }
foreach ($r in ($dnsBad | Sort-Object Domain)) {
    Write-Output ('  {0,-40} {1}' -f $r.Domain, $r.DNS)
}

Write-Output ''
Write-Output '=== HTTPS failures (DNS fine, request did not return a status) ==='
$httpBad = @($bad | Where-Object { $_.DNS -eq 'ok' })
if ($httpBad.Count -eq 0) { Write-Output '  (none)' }
foreach ($r in ($httpBad | Sort-Object Domain)) {
    Write-Output ('  {0,-40} {1}' -f $r.Domain, $r.HTTP)
}

Write-Output ''
Write-Output '=== HTTP status by domain (non-2xx/3xx first) ==='
foreach ($r in ($good | Where-Object { $_.HTTP -notmatch '^[23]' } | Sort-Object Domain)) {
    Write-Output ('  {0,-40} {1}' -f $r.Domain, $r.HTTP)
}
if ($IncludeOk) {
    Write-Output ''
    Write-Output '=== all reachable ==='
    foreach ($r in ($good | Sort-Object Domain)) {
        Write-Output ('  {0,-40} {1}' -f $r.Domain, $r.HTTP)
    }
}
