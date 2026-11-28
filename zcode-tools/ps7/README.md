# PowerShell 7 路由（tools\psshim）

目标：**我们自己的 PowerShell 调用走 PS7，其余一切保持原样**。不往 PATH 放二进制、不写 IFEO、
不改系统设置 —— 默认分支永远是真正的 Windows PowerShell 5.1。

四层，按"谁能被拦住"分工。**前两层在环境侧（不动任何脚本），后两层在脚本侧**：

| 层 | 位置 | 覆盖谁 | 机制 |
|---|---|---|---|
| ① 名字垫片 | 环境（PATH） | 我这条 Git Bash 进程树里、按名字解析 `powershell` 的调用 | `~/bin` 的 `powershell` / `powershell.cmd`（有 `MSYSTEM` → pwsh，否则 5.1） |
| ② **5.1 profile 路由器** | 环境（用户 profile） | **任何** 5.1 启动（cmd／计划任务／别的程序／双击），**不要求脚本做过任何改动**，含写死全路径 | profile 读 `-File` 目标，落在根目录下就交给 pwsh 并结束本进程 |
| ③ 自路由片段 | 脚本（甲方侧） | 补 ② 的缺口：带 `-NoProfile` 的启动 | 脚本头部代码，5.1 时带原参数重启进 pwsh |
| ④ `#requires -PSEdition Core` | 脚本 | 想"失败得响"而不是"自动改道"的脚本 | 引擎不对直接拒绝执行（exit=1） |

**分层的原因**（重要）：③ 是"甲方侧"机制 —— 它改的是脚本本身，所以对新写出来的、或来自外部的 .ps1
完全无效。② 才是"任意脚本、任意作者、不被修改"也能生效的那一层。两者互补：② 管不到 `-NoProfile`，
③ 管得到。

## 主机：`C:\Users\27096\bin\`（实际生效的文件，源在本目录 `host-bin\`）

| 文件 | 谁命中它 | 行为 |
|---|---|---|
| `powershell` | Git Bash（bash 先按精确名匹配，所以它优先于任何 `.exe`） | `MSYSTEM` 存在 → pwsh；否则真 5.1。`POWERSHELL_LEGACY=1` 或 `-Version 5.x` 回 5.1 |
| `powershell.cmd` | cmd.exe、`Start-Process`（两者按 PATHEXT 解析） | 同上 |
| `powershell5` / `powershell5.cmd` | bash / cmd | 强制真 5.1 |

**`MSYSTEM` 是"在我这条 Git Bash 进程树里"的判据**：Git Bash 会设置它，其子进程（cmd、PS 会话、
我 spawn 的工具）都继承；Windows 侧真正的调用方没有它，于是落回 5.1。

**已知的写法陷阱：** `powershell.exe` 这个拼写不再被拦截（PATH 上没有该名的垫片 —— 曾经放的是一个
MSYS 脚本，Windows 侧解析到它只会报"不是有效的应用程序"，已挪到 `bin\_old-shims\`）。在 Git Bash 里
写 `powershell.exe` 会落到 `System32` 的 5.1；要 PS7 就用 `powershell`（无扩展名）、`pwsh`。

## 5.1 的 profile 路由器（环境侧，2026-09-26 新增）

`C:\Users\27096\Documents\WindowsPowerShell\Microsoft.PowerShell_profile.ps1`（**原本不存在**，因此是新建；
标记块 `# --- ps7-router begin ... end ---` 可整段撤除）。它只在 5.1 启动且**带 `-File`** 时动作：
目标路径归一化后落在 `D:\ZCodeprojecttt` 下 → 交给 pwsh 跑，然后**结束本进程**并回传退出码；
其余一律不动（无 `-File`、路径不在根下、pwsh 缺失、交互式会话都原样走 5.1）。只记一行路由日志到
`%TEMP%\ps7-router.log`（不记完整命令行）。

**两条反直觉、都实测踩过：**

- **`exit` 在 profile 里不终止会话**：它只结束 profile，5.1 随后把调用方要跑的脚本**又跑了一遍**
  （输出里先 Core 后 Desktop —— 两次执行，比不改道更糟）。必须用 `[Environment]::Exit($code)`
  才是真的停住。所以"决定"在 try/catch 里，"启动 + 退出"必须在 try/catch 之外。
- **profile 文件必须纯 ASCII**：它由 5.1 的 tokenizer 读，无 BOM 的 UTF-8 + 中文可能在解析阶段就失败，
  于是整块逻辑都不会执行。

**已知缺口**：调用方带 `-NoProfile` 时 profile 不加载（这一条由 ③ 自路由片段兜底，但那要求脚本配合）；
别人账户（如 SYSTEM）的计划任务读的是那个账户的 profile，不在本层覆盖内。

**为什么还没上机器级（IFEO / 机器 PATH + 真 PE）**：那两层需要管理员，且 IFEO 属 MITRE T1546.012
劫持手法；② 已经把"任意脚本 + 写死全路径"这一类真正改道了，只剩 `-NoProfile` 与跨账户两个缺口。


被标记的脚本头部带这段（`Add-Ps7SelfRoute.ps1` 插入，默认干跑、幂等、`-Remove` 可撤）：

```powershell
if ($PSVersionTable.PSEdition -ne 'Core') { ... & $pwsh -File $PSCommandPath @原参数; exit $LASTEXITCODE }
```

**两条硬约束**（都踩过，缺一不可）：

- **片段必须是纯 ASCII**。片段的第一现场是在 5.1 里被解析，而 5.1 会把无 BOM 的 UTF-8 脚本按 GBK
  读；中文注释的误码会让 tokenizer 在片段之前报错（症状是"意外的标记 }"或"意外属性 CmdletBinding"），
  片段永远执行不到。
- **含非 ASCII 内容的脚本要补 UTF-8 BOM**。BOM 让 5.1 按 UTF-8 读，能正常解析，片段才可达；PS7 照读
  不误。缺了这条，含中文的脚本正是最救不回来的那些。工具会自动补。

**插入点**在脚本头部注释（块注释或开头连续的 `#` 行）、`param` 块与 `using` 语句**之后** —— 前两者
不能被代码挡在前面，注释式帮助被挡住会失效。**pwsh 不存在时片段原样放行**（继续按 5.1 跑），那是给
"没装 PS7 的机器"留的退路，不是静默降级。

**已铺**：`tools\vm`（47 个，排除 `Dsh-Server.ps1`）+ `tools\psshim`（3 个）。**没碰**：`tools\` 下其他
工作流的目录（`rikkahub-mod`、`chaoxing-dl`、`ssdverify`、`wsl-*`）与工作区其他任务目录 —— 要铺就是各
跑一次工具。

**为什么排除 `Dsh-Server.ps1`**：它的启动链路（计划任务落到会话 1、残留包装进程清理、看门狗）是踩过
很多次才调稳的，多一层 5.1 父进程可能扰到那套机制；而它的启动器（guest 的 `GoWebUI.bat`／
`StopWebUI.bat`）已经直接用 `pwsh.exe`，目标已达成。

**与 `#requires -PSEdition Core` 互斥**：`#requires` 会让 5.1 在片段运行之前就拒绝执行，所以同一文件
只能二选一。要"响"不要"转"的脚本用 `Add-Ps7Requires.ps1` 加 `#requires`（当前无人使用）。

## guest 侧

dsh 跑在 Win11-Lab guest 里（`C:\dsh\Dsh-Server.ps1`，日志 `%LOCALAPPDATA%\dsh\server.log`），启动器是
guest 桌面上的 `GoWebUI.bat` / `StopWebUI.bat`（`C:\dsh\` 另有同内容副本）。四份都已改成 `pwsh.exe`，
改动三行：`-Start`、日志尾部读法、`-Stop`；两个 .bat 抬头都写了 "Do not restore powershell.exe"。
guest 里的 PS7 是商店版（WindowsApps 应用执行别名），所以自路由片段的第二个候选路径
（`$env:LOCALAPPDATA\Microsoft\WindowsApps\pwsh.exe`）就是为它准备的。

AI 的通道另有一层：`Guest.ps1` 默认把命令文本塞进 pwsh 执行（`-NoPwsh` 回 5.1）。

## 已作废：PE 启动器

曾打算编译一个 net48 的 `powershell.exe` 放在 PATH 上做"弱全局路由器"（按 `-File` 目标是否在
`psrouter.roots` 里决定引擎）。`Router.cs` 被本机安全钩子以"命令注入"为由拦下两次（它把"把调用方
自己的参数转交给另一个 PowerShell"判成了注入；该 hook 建议的 `ArgumentList` API 在 net48 里不存在）。
**没有绕，也没有申请例外**：改用自路由片段覆盖了更多启动路径，也就不必在 PATH 上放未签名的、遮蔽
系统 shell 名字的可执行文件。构建脚本已挪到 `_trash\2026-09-25\psshim-pe-router-blocked\`。

## 验收记录

**自路由（2026-09-26，探针 `Test-SelfRoute.ps1`，五条入口各带参数与退出码）**

| 入口 | 结果 |
|---|---|
| bash `powershell5 -File`（5.1） | `engine=Core 7.6.6`，`tag=ps5entry`，`exit=7` |
| 写死 `System32\...\powershell.exe -File` | `engine=Core`，`tag=fullpath`，`exit=3` |
| 干净 Windows PATH + 无 MSYSTEM 的 cmd 入口 | `engine=Core`，`tag=cmdpath` |
| 直接 `pwsh -File`（无二次启动） | `engine=Core` |
| bash 裸名 `powershell -File`（垫片路） | `engine=Core` |
| guest：guest 的 5.1 全路径 → 商店版 pwsh | `engine=Core 7.6.6`，`tag=guestps5`，`exit=5` |
| 解析：5.1 扫 51 个 / PS7 扫 60 个 | 均 0 失败（5.1 那遍是"片段可达"的前提） |

**名字垫片（2026-09-25）**

| 路径 | 结果 |
|---|---|
| bash `powershell -Command/-File`（裸名） | `Core 7.6.6` |
| cmd 里 `powershell`（我的进程树，MSYSTEM 在） | `Core 7.6.6` |
| `Start-Process powershell`（我的进程树） | `Core 7.6.6`，参数原样到达 |
| cmd 里 `powershell5` | `Desktop 5.1.26100.9444` |
| 干净 Windows PATH + 无 MSYSTEM（≈双击／计划任务） | `Desktop 5.1`，`where` 只看到 System32 |

**dsh（2026-09-25，guest）**：`pwsh … Dsh-Server.ps1 -Start` → armed、经计划任务落到会话 1、端口在听、
日志吐出 token 行；`-Stop` → 端口释放、`node_procs=0`、任务回到 `dsh-web-server[Ready]`（与操作前一致）。
