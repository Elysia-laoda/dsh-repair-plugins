# zcode-tools — ZCode 时期的通用小工具（打包副本）

2026-08~10 在 ZCode 工作区（`D:\ZCodeprojecttt`）做的一批单文件脚本。2026-11-28 由会话考古（ZCode 会话库 122 个会话 + `_handover-dsh\TOOLS.md`）逐项核实后收进这里，**只收"换机还有用"的那部分**。

- 路径、主机名、`D:\VMs` 之类都是 as-built 值，换机要按自己环境改。
- 凭据一律不进来：guest 口令走环境变量 `VMLAB_PW`；DPAPI 凭据文件、VM 密码、VNC 密码都不在本仓库。
- 每个脚本都带「自路由片段」（PS 5.1 启动时会把自己重启进 pwsh 7），实现见 `ps7/`。

---

## ps7 — PowerShell 5 → 7 路由

| 文件 | 作用 |
|---|---|
| `Add-Ps7SelfRoute.ps1` | 给 `.ps1` 注入自路由片段（含非 ASCII 时补 UTF-8 BOM）；`-Remove` 可撤 |
| `Add-Ps7Requires.ps1` | 另一种注入：`#requires -PSEdition Core`（要"失败得响"而不是静默转换时用） |
| `Test-SelfRoute.ps1` | 验收探针：报告自己跑在哪个引擎、参数与退出码是否保真 |
| `profile-router.ps1` | 写进 5.1 用户 profile 的托管块：带 `-File` 且目标在指定根下时改道 pwsh —— **唯一不需要脚本配合的一层** | **只对加载 profile 的调用方有效**：`-NoProfile` 会绕过它；`$__r7Roots` 写死 `D:\ZCodeprojecttt`，换工作区必须改 |
| `host-bin/` | `powershell` / `powershell.cmd` / `powershell5` / `powershell5.cmd` 四层名字垫片（装进 `$HOME\bin` 并保证在 Git Bash PATH 首位） |

**两条例外**：`#requires` 与自路由片段互斥（前者先于片段拒绝执行）；脚本本体不能含 PS7 解析期语法（三元 `?:` 会让 5.1 直接 ParserError，片段没机会跑）。

---

## vm — 虚机通道与抓帧

| 文件 | 作用 | 注意 |
|---|---|---|
| `Guest.ps1` | 主机→Win11-Lab 客机：WinRM 优先、vmrun 兜底，base64 过边界 | DPAPI 凭据换机作废，重跑 `-SaveCredential` |
| `Enable-GuestWinRM.ps1` / `Enable-HostWinRMClient.ps1` | 开通 WinRM 两件套 | 主机侧要一次提权；缺 `LocalAccountTokenFilterPolicy=1` 会 Access Denied |
| `Invoke-GuestBash.ps1` | 往 arch-vm 送 bash 脚本并取回输出 | 口令从 `VMLAB_PW` 读；根因是 `vmrun runScriptInGuest` 不回传 stdout，所以用"投递→重定向→取回" |
| `capture-vm-window.ps1` | 按窗口标题 `PrintWindow(PW_RENDERFULLCONTENT)` 抓帧 | **本机 GDI `BitBlt` 全屏恒黑**，只能抓窗口；判据看亮度统计 |

---

## screen — 屏幕与 OCR

| 文件 | 作用 | 注意 |
|---|---|---|
| `ocr-file.ps1` | 任意图片走 WinRT OCR 出文字 | **必须真 5.1 + `-NoProfile`**（PS7 没有 WinRT 投影）；中文小字不可靠，要精度换 RapidOCR |
| `capture-dsh-window.ps1` | 抓 DSH 桌面窗口做视觉验收（带自路由片段） | 输出目录写死，换机要改 |

---

## net — 网络与代理

> 虚机网络 + 代理的完整调整记录（VM 走 NAT、`mode: rule`、`#proxy` 后缀、`dns-hijack`、两条已失效的旧修法）见
> [`docs/dsh-new-machine-plugins.md`](../docs/dsh-new-machine-plugins.md) 的 **2.6 · 虚机网络与代理调整**。下面三个脚本是那套结论的判据工具。

| 文件 | 作用 | 注意 |
|---|---|---|
| `Ensure-Proxy.ps1` | 判断 Clash Verge 的 TUN 是开是关，需要时经命名管道打开并用真实下载量复核 | 绑死 Clash Verge 的配置目录、`verge-mihomo` 管道、`Meta` 网卡；换客户端即失效 |
| `Test-WebMatrix.ps1` | 179 个域名的 DNS+HTTPS 连通矩阵（约 30 秒） | 403/404/421 是 Cloudflare 正常拒绝，不是故障；域名清单会腐化 |
| `Get-MihomoDns.ps1` | 直接问 mihomo 自己怎么解析某域名；带 FlushCache/Reload/PatchDns 等开关 | 同样绑死 Clash Verge |

---

## hardware — 硬件诊断

| 文件 | 作用 | 注意 |
|---|---|---|
| `ssdverify/SsdVerify.cs` + `Probe-Smart.ps1` + `存储介质检测报告.md` | 容量/别名验证：先写满带索引的块再回读比对 + SMART | **必须写满再验**（环形缓冲会让"写一块读一块"永远通过）；只读红绿扫描查不出虚标；报告可当模板 |
| `usbwatch.ps1` | 被动监听键盘/hub 是否离开 USB 总线 | 用 `cfgmgr32`（约 0.2 ms/次），`Get-PnpDevice` 要 1.1 s 撑不起 200 ms 轮询 |
| `cpu-core-topology.ps1` | 量 P/E 核拓扑 + 读 vmx 配置 | 结果只对当台机器成立；真正值钱的是 P 核钉扎配方 |

> `ssdverify.exe` 与一次性的 `logs/`、`.mimosa/` 运行产物没有入库；需要时用 `csc`/`dotnet` 就地编译 `SsdVerify.cs`。

---

## misc — 其它

| 文件 | 作用 |
|---|---|
| `Run-QrDecode.ps1` | 解 systemd-bsod / drm_panic 蓝屏二维码，还原内核 panic 全文（编码是 7 字节小端一组，不是普通大整数；Python 3.11+ 要先关 `int()` 的 4300 位上限） |
| `ClipBridge.ps1` | 宿主↔VM 剪贴板桥（轮询两个隐藏文本文件） |

---

## 没进来的（以及为什么）

`ArchVm.ps1`（脚本里明文写了客机口令）、`Invoke-VncInject.ps1`（含 VNC 口令）、Bliss GRUB 四件套、`Shot-AndroidVm.ps1`（Workstation 已把 `captureScreen` 划成 guest op）、`macos-*` 全线（2026-10-02 用户叫停）、`Set-MihomoFakeIpFilter.ps1` / `Probe-Control.ps1` / `Reload-Mihomo.ps1`（前提消失或被别的脚本吸收）、`zencc` 类项目（有自己的仓库）。

需要这些原件的，去 ZCode 工作区 `D:\ZCodeprojecttt\tools\` 找；本仓库只保证"换机立刻能用"的那部分。
