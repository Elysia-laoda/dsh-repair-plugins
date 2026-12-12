# DSH 新机插件安装清单

基线：**DSH desktop `0.2.2-rc.5`**（`dsh-tools` / `dsh-settings` / `dsh-llm` / `dsh-subprocess-local` 同版本）。
档案：`%USERPROFILE%\.dsh\profiles\desktop`。
版本列是本机 as-built 实测值，可直接当新机锚点。安装完成后请按 [维修清单](./dsh-plugin-recheck-list.md) 做一次升级复检。

---

## 0. 前置与纪律

- 一律走 `plugin_manager` 的 `install_bundle`，**不要手改 `node_modules`**：它会写 `dependencies` 与 `dsh.profile.bundles` 并跑 pnpm。
- 装前先查 peer（`npm view <pkg> peerDependencies`），别等门禁拒绝再回头找版本。
- 私有插件走 `link:` 三件套（见第 4 节），缺一件升级时就被回收。
- 装/卸之后**回查 `cordis.patch.yml` 的 doctor 行**（见第 3 节）。

---

## 1. 必装 8（装完直接启用）

| # | 包名 | 版本 | 作用 | 备注 |
|---|------|------|------|------|
| 1 | `dshmarket` | 1.86.1 | 插件市场 | 与 `dsh-web-plugin-manager` 同功能，二选一 |
| 2 | `dsh-better-sidebar` | 0.33.0 | 侧边栏增强 | 建议关 `tabsEnabled.subagent` |
| 3 | `dsh-context` | 0.90.1 | 上下文管理 | |
| 4 | `dsh-cost-meter` | 1.9.104 | 费用计量 | |
| 5 | `dsh-vision-router` | 3.5.0 | 本地识图（免密钥） | **名字是 router**，不存在 `dsh-vision-route`；日常识图默认走 vlkit，它只兜底 |
| 6 | `@liustack/modsearch` | 5.10.17 | 搜索/抓取后端 | 装后把 `web` 的 provider 指过来 |
| 7 | `dsh-mnemon` | 0.5.x | 记忆层 | 默认三档策略，另 4 个策略变体保持禁用 |
| 8 | `dsh-notify-me` | 1.28.8 | 通知 | 纯宿主侧 |

---

## 2. 推荐扩展（按需启用）

| 包名 | 版本 | 说明 |
|------|------|------|
| `dsh-update-checker` | 1.7.3 | 更新提示（会顺手批量升插件，升完记得复检） |
| `dsh-strata` | 0.12.1 | 会话滚动条地图（纯视觉，无落盘、无工具调用） |
| `dsh-free-search` | 0.9.99 | 免费搜索池 |
| `@wxg-prc-cpg/browser-skill-dsh-plugin` | 0.6.0 | 浏览器自动化；**还需外部 `bsk` CLI 在 PATH**，否则 `bsk_*` 只给安装指引 |
| `@tt-a1i/archify-dsh` | 1.1.0 | 架构图 |
| `dsh-taskboard` | 0.10.2 | 任务看板 |
| `dsh-easyrewrite` | 3.1.0 | 改写 |
| `upstream-radar` | 0.45.0 | 上游动态 |
| `dsh-session-explorer` | 0.5.0 | 会话检索；**打过 node_modules 补丁**，见维修清单 |
| `dsh-blender-plugin` | 3.0.6 | Blender 建模（bundled skill） |
| `dsh-tray-launcher` | ~1.5.x | 可选，托盘启动（当前未装） |

---

## 2.5 技能与本地工具（不装插件，但新机要一起带走）

技能是纯 Markdown（`~/.dsh/skills/<name>/SKILL.md`），不经过插件系统；下面这些是本机日常真正在用的，缺了能力会明显缩水。

| 能力 | 本机位置 | 说明 | 新机怎么拿 |
|---|---|---|---|
| **视觉（默认路径）** | 技能 `~/.dsh/skills/aliyun-vl/`（源：[dsh-skills/aliyun-vl](https://github.com/Elysia-laoda/dsh-skills)）+ 工具 `~/.dsh/tools/vlkit/`（源：[vlkit](https://github.com/Elysia-laoda/vlkit)） | 阿里云百炼 `qwen3-vl`（看图/OCR/批量结构化）+ ASR。**默认走这条**，Vision Router 只兜底和做纯本地像素工具（2026-10-30 决定，OVH 匿名链 2 次/分钟限流） | clone 两个仓库；技能复制到 `skills/aliyun-vl`，密钥走 `ALIYUN_KEY_CSV` 或 `vlkit.local.json` |
| **视频制作 / 拆解** | `~/.dsh/skills/video-craft`（**junction** → `D:\dshproject\video-craft-kit`，后者是 [Elysia-laoda/video-craft](https://github.com/Elysia-laoda/video-craft) 的 git 克隆） | 统一入口：Remotion 代码成片（踩点、字幕轴、音效对齐）与拆片（抽帧、OCR 时间轴、BPM、评论） | `git clone https://github.com/Elysia-laoda/video-craft.git D:\dshproject\video-craft-kit`，再建 junction 覆盖 `skills/video-craft` |
| **产品片 / 镜头卡** | `~/.dsh/skills/video-shotcraft`（**junction** → `D:\dshproject\video-shotcraft`，源：第三方 [Vincentwei1021/video-shotcraft](https://github.com/Vincentwei1021/video-shotcraft)） | 真实页面录制、镜头卡、Ink Press 模板、音效候选与对齐 | `git clone https://github.com/Vincentwei1021/video-shotcraft.git` 到同一路径，再建 junction |
| **音乐识别** | 技能 `~/.dsh/skills/find-video-bgm/`（源：[dsh-skills/find-video-bgm](https://github.com/Elysia-laoda/dsh-skills)）+ 工具 `~/.dsh/tools/find-bgm/`（源：[find-bgm](https://github.com/Elysia-laoda/find-bgm)） | 认 BGM、扒音频、判断两段是否同源、按实测参数复刻 | clone 两个仓库；技能复制进 `skills/`；音频素材不入库，用脚本重拉 |
| **数字电路** | 技能 `logisim`（第三方 [HJWqa/Logisim-SKILL](https://github.com/HJWqa/Logisim-SKILL)，MIT）与 `logisim-classic-lab-workflow`（随工具仓库的 `skills/`）+ 工具 `~/.dsh/tools/logisim-classic-lab-tools/`（上游 [Tebie888/logisim-classic-lab-tools](https://github.com/Tebie888/logisim-classic-lab-tools)，MIT） | 无 GUI 读写/渲染/仿真 `.circ`（含 Logisim-HUST 2.15） | clone 上游工具仓库 + HJWqa 技能仓库，技能分别落到 `skills/logisim`、`skills/logisim-classic-lab-workflow` |
| 其余技能 | 全部在 [Elysia-laoda/dsh-skills](https://github.com/Elysia-laoda/dsh-skills)（15 份，含本表未单列的 `agent-prompt-patterns`、`assertion-selfcheck`、`creative-divergence`、`visual-verification-discipline`、`third-party-skill-audit`、`command-guard`、`zcode-host-handover`、`bilibili-comments`、`borrow-library-navigation`、`ai-image-generation`、`illustration-to-live2d`、`code-rendered-video`、`novel-revision`） | `git clone` 后把需要的目录复制进 `~/.dsh/skills/`；路径里用 `<user>` 占位，替换成本机用户名 |

> 用 **junction 的技能**（`video-craft`、`video-shotcraft`）要注意：目标目录被移走或改名后，技能不会报错，只是在会话里**静默消失**。新机建链接时用绝对路径。

---

## 2.6 远古工具（ZCode 时期 2026-08~10 做的）

来源：ZCode 会话库（`~/.zcode/cli/db/db.sqlite`，122 个会话）+ `_handover-dsh\TOOLS.md`；每条都用 `Test-Path` 与 `gh repo list` 实核过。**能单文件带走的已打包在本仓库 [`zcode-tools/`](../zcode-tools/README.md)**（26 个文件，含 `ps7`/`vm`/`screen`/`net`/`hardware`/`misc` 六组），换机直接拷目录，不必回 ZCode 找。

### 必带

| 工具 | 用途 | 位置 | 换机注意 |
|---|---|---|---|
| **powershell7-routing** | PS5 调用→PS7 的整套路由：`host-bin` 四层垫片 + 自路由注入器 + profile 路由器 | <https://github.com/Elysia-laoda/powershell7-routing>（本机打包副本 `D:\ps7-routing-repo`；真源 `tools\psshim`） | 垫片装进 `$HOME\bin` 并确保它在 Git Bash PATH 首位；profile 路由器的 `$__r7Roots` 写死 `D:\ZCodeprojecttt` 必须改；**`-NoProfile` 会绕过 profile 路由器**（实测 2026-11-28）；PS7 已升到 **7.7.0**（文档里记的是 7.6.6） |
| **command-guard** | 删除前置绊线（见 §4，不重复） | 仓库 + 本机克隆 | — |
| **Guest.ps1** | 主机→Win11-Lab 客机命令通道（WinRM 优先、vmrun 兜底，base64 过边界） | `tools\vm\Guest.ps1` | DPAPI 凭据换机作废，重跑 `-SaveCredential`；`vmrun` 路径写死 |
| **Invoke-GuestBash.ps1 / capture-vm-window.ps1 / ocr-file.ps1** | 客机跑 bash 取回输出；PrintWindow 抓窗口；WinRT OCR | `tools\wsl-arch-dotfiles\`、`tools\` | 见下方三条机制；`ocr-file.ps1` 必须真 5.1 + `-NoProfile` |
| **ssdverify** | 容量/别名验证：写满再逐块回读 + SMART | `tools\ssdverify\` | 只读红绿扫描查不出虚标；SMART 要管理员 |
| **powershell-safe-delete** | `Remove-Safely` 送回收站 + `Get-RecycledItem` / `Restore-RecycledItem` 还原（`Remove-Item` 从不走回收站） | <https://github.com/Elysia-laoda/powershell-safe-delete>（原 `D:\ZCodeprojecttt\powershell-safe-delete`；2026-11-28 抢救发布） | 模块本体只有 `.psd1` + `.psm1`；原目录里的会话导出没有入库 |

### 按需

- **网络侧**（价值在写法不在结论）：`tools\net\Ensure-Proxy.ps1`、`Test-WebMatrix.ps1`；`Test-CnMirrors` / `Test-PipMirror` / `Get-MihomoDns` 只在还用 Clash Verge TUN + 命名管道时才有意义。
- **虚机侧**：`tools\wsl-arch-dotfiles\{ArchVm,Run-QrDecode,ClipBridge,Invoke-VncInject}.ps1`、`cuttlefish-android17`（要 `cuttlefish-base` deb）。
- **一次性但可复用**：`keydiag`（判读表值钱：扫描码错位=矩阵短路；cfgmgr32 采 0.2 ms vs `Get-PnpDevice` 1.1 s）、`cpu-core-topology.ps1`（P 核钉扎配方值钱）、`docx-five-tables`（结构层→渲染层双层验法）、`chaoxing-dl`、`pixel-driven-desktop-automation`（已发布）、`handwrite-ime`（已发布，本机两份是迁移前旧拷贝）、`zcode-whale-whisper`（**已发布**在 [whale-whisper](https://github.com/Elysia-laoda/whale-whisper) 的 `zcode/` 目录；但功能落后于同仓库 `dsh/` 那半，落后的是特性不是文件）。

### 不必带（已作废）

`macos-*` 全线（2026-10-02 用户叫停，只留 `macOS-VM-HANDOFF.md`）、`Set-MihomoFakeIpFilter.ps1`（运行时已是 `redir-host`，没有 fake-ip 池）、`Probe-Control.ps1` / `Reload-Mihomo.ps1`（被 `Get-MihomoDns -Reload` 吸收）、`Shot-AndroidVm.ps1`（Workstation 把 `captureScreen` 划成 guest op）、Bliss GRUB 四件套、`Install-GuestPwsh7.ps1`（客机实际从商店装）、`zcode-integration`（绑 ZCode 0.16.9）、`zorvai-issue`（别人的 issue 草稿）、`enumcc`（依赖 `_ref\toolchain` 79 MB 自拼 dex，仓库不含）、`sms-code-relay`（与换机无关）。

### 虚机网络与代理调整（为让客机好用而改的 VPN）

宿主 Clash Verge Rev（TUN 适配器 `Meta`、DNS `198.18.0.2`）牵着三台 VM 的出网。下面是为"客机也能上网 / 下包 / 拉镜像"改过的设置。**持久层是 `profiles\Merge.yaml`**：GUI 写的 `config.yaml`、生成的 `clash-verge.yaml` 都会被订阅或 GUI 覆盖。

| 调整 | 为什么 | 现在 |
|---|---|---|
| VM 设 `ethernet0.connectionType = "nat"` | **缺这行默认是 BRIDGED**：macOS 客机落到校园网 `10.34.x`，TLS 被锐捷自签证书 MITM（App Store / iCloud / 系统更新全坏，`O=Ruijie` 证书同时冒充 apple.com 与 swcdn.apple.com）；改 NAT 走宿主 TUN 后恢复真证书 | 仍应如此，查任何"客机网诡异"先看这行 |
| 提权启动 `VMnetDHCP` + `VMware NAT Service` | 两个服务的启动类型是"自动"却可能已停止 → 客机没网关没租约（`en0` inactive、`ipconfig getpacket` 空） | 排障第一步 |
| `Merge.yaml` 里固定 `mode: rule` | GUI 切到 **global** 会让国内站全挂（同一 179 域名探针：global 失败 11、rule 4–5；百度/淘宝 RST、CERNET 镜像 TLS 失败）；运行时 `PATCH /configs` 在重启后会被 GUI 选择覆盖 | 已固化，重启后仍生效 |
| 去掉 `nameserver-policy` 里的 `#proxy` 后缀 | 订阅写的 `https://dns.google/dns-query#proxy` 被 mihomo 当成**网卡名**（profile 里没有叫 `proxy` 的组）→ `geosite:tld-!cn` 整桶失败，`.dev` / `.io` 全部 SERVFAIL | 已在 Merge.yaml 覆盖，改完**重启 GUI** 才生效 |
| 不要改客机里的 DNS | TUN 有 `dns-hijack: any:53`，客机发往 223.5.5.5 / 8.8.8.8 / 网关的查询都被 mihomo 接管；换解析器会得到字节相同的 SERVFAIL | 永久结论 |
| 不要 `PATCH interface-name` | 绑到具体网卡会与 TUN/gvisor 的出站处理打架，代理整体坏掉（百度直接 `SSL connection could not be established`），清回 `""` 即恢复 | 永久结论 |

**两条已失效的旧修法**：① `fake-ip-filter` 那套（把域名加白，避免 `198.18/16` 骗过带保留网段防护的抓取器）在 2026-09-26 运行配置切成 `redir-host` 后**不再生效**，别照着修；② service mode 把 mihomo 的运行配置挪到 `C:\ProgramData\clash-verge-service\users\<hash>\runtime` 后，`PUT /configs` 热重载被拒（`path is not subpath of home directory or SAFE_PATHS`），**改完只能重启 GUI**。

> 判据工具：`tools\net\Test-WebMatrix.ps1`（179 域名 DNS+HTTPS 矩阵，能分清"路由错"和"站点说不"）、`Get-MihomoDns.ps1`（直接问核心怎么解析，`-FlushCache/-Reload/-ShowConfigs`）。样板用法：把探针推进客机跑，别在宿主上猜。

### 三条与机器无关的机制（比脚本值钱）

1. **抓窗口只能用 `PrintWindow(PW_RENDERFULLCONTENT)`**：本机 GDI `BitBlt` 全屏恒黑；判据看亮度统计（`unique_lum` / `black_ratio`），别肉眼看。
2. **WinRT 只能真 5.1**：PS7 没有 WinRT 投影 → 这类脚本写 `#requires -PSEdition Desktop`，而注入器靠"跳过任何 `#requires -PSEdition`"自动不去动它。
3. **自路由片段的两条例外**：与 `#requires` 互斥（后者先于片段拒绝执行）；脚本本体不能含 PS7 解析期语法（三元 `?:` 会让 5.1 直接 ParserError，片段根本没机会跑），运行期特性（如 `-Parallel`）不受限。

> 覆盖现状：`tools\psshim` 3/3、`tools\net` 6/6 带自路由片段，`tools\vm` 47/65；`tools\host` **0/2** 是漏网的两个（正好是要作废的那两个）。

---

## 3. 装完必须立刻禁用（否则整页起不来）

| 包名 | 版本 | 为什么 |
|------|------|--------|
| `@linxin666/dsh-doctor` | 0.3.24 | 仍注入 0.2.x 已移除的客户端服务 `settingsScope`；客户端启动**全有或全无**，一条 pending 就整页失败。宿主侧 `fiberPhase` 会显示 `active`，别被误导 |

在 `cordis.patch.yml` 追加（带注释，防止后人误删）：

```yaml
# doctor still injects the pre-0.1.7 client service settingsScope; while enabled
# it stays pending forever and the client boot fails all-or-nothing.
- id: doctor
  disabled: true
```

> 这行是保命行。`plugin_manager` 每次重写 patch 都可能丢掉它，装/卸后必须回查。

---

## 4. 本机私有插件（`link:` 三件套）

| 包名 | 版本 | 来源 | 本机源目录 |
|------|------|------|-----------|
| `dsh-command-guard` | 0.2.0 | <https://github.com/Elysia-laoda/command-guard>（`adapters/dsh/`） | `D:\ZCodeprojecttt\command-guard\adapters\dsh` |
| `dsh-whisper-whale` | 0.1.0 | <https://github.com/Elysia-laoda/whale-whisper> | `D:\dshproject\whale-whisper\dsh` |
| `dsh-creativity-nudge` | 0.1.0 | <https://github.com/Elysia-laoda/dsh-creativity-nudge> | `D:\dshproject\dsh-creativity-nudge` |
| `dsh-ask-guard` | 0.1.0 | <https://github.com/Elysia-laoda/dsh-repair-plugins>（`packages/dsh-ask-guard`） | `D:\dshproject\dsh-repair-plugins\packages\dsh-ask-guard` |
| `dsh-hide-context-rows` | 0.1.0 | 同上（`packages/dsh-hide-context-rows`） | `D:\dshproject\dsh-repair-plugins\packages\dsh-hide-context-rows` |
| `dsh-cot-translation-fallback` | 0.1.1 | 同上（`packages/dsh-cot-translation-fallback`） | `D:\dshproject\dsh-repair-plugins\packages\dsh-cot-translation-fallback` |
| `dsh-dialogue-search` | 0.3.1 | <https://github.com/Elysia-laoda/dsh-dialogue-search> | `D:\doubaoprotecttt\dsh-dialogue-search`（`lib/`、`dist/` 不入库，从源码装要先 `pnpm install && pnpm build`） |

### 4.1 内置实验特性：思考过程翻译（与 hide-context-rows 同属对话渲染层）

不是插件，是 DSH 自带的实验特性：把**展开后的思考正文**翻译成目标语言（折叠摘要保持原文）。

- **形态**：官方 bundle `@deepseek-ai/dsh-experimental-cot-translation-bundle`（v0.2.1-alpha.2 引入，默认关闭）+ profile patch 里的 `cot-translation` 条目。
- **本机配置**（`cordis.patch.yml`）：

  ```yaml
  # 思考过程翻译：付费 DeepSeek Flash（账号）+ 简体中文
  - id: cot-translation
    name: "@deepseek-ai/dsh-experimental-client-ui-cot-translation"
    config:
      provider: deepseek-account
      targetLanguage: zh-CN
  ```

- **开法（GUI）**：插件页 → 官方分组 → 实验性插件旁的「更多」→ 思考过程翻译 → 详情里选翻译服务与目标语言。
- **服务**：Bing（默认）/ Google / 付费 DeepSeek Flash（本机选 `deepseek-account`）；目标语言 `auto` 跟界面语言，也可 `zh` / `en` / `ja`。
- **行为**：只翻展开的思考正文；折叠摘要保留原文；展开区有「查看原文 / 查看译文」切换；原文始终留在 Session 与模型上下文里；译文按 Session 缓存，重开可复用。
- **代价与风险**：展开的思考内容会发给所选服务（匿名 Bing/Google 端点可能限流，大陆可达性看网络）；付费 Flash 是**每个未缓存片段一次独立查询**（关闭思考）；单次请求有 4000 UTF-16 字符上限。
- **回退链（2026-12-06 起）**：本机额外装了 `dsh-cot-translation-fallback`（见 §4）。主 provider 仍是 `deepseek-account`；登录态失效（token 过期 / 未登录 / 额度用尽 / 请求失败）时，同一片段自动改走已配置的阿里云 OpenAI 兼容路由（`llm-pi-ai` 的 `ali`，默认 `deepseek-v4.1-flash-1017`）。回退结果沿用 translator 的会话缓存；主路由失败后冷却 120s，冷却期内直接走回退。审计：`~/.dsh/logs/cot-translation-fallback.jsonl`。宿主插件，profile patch 热加载，不需要重启。**档位与模型能力必须对得上**：`ali` 的 `deepseek-v4.1-flash-1017` 只声明 `low/medium/high`，宿主 `prepareCall` 对未声明的档位不夹取、直接抛 `UNSUPPORTED_REASONING_EFFORT`（2026-12-12 现场故障就是这个：每次回退都在发请求前被打死，还被 translator.storage 掩成 `TRANSLATION_STORAGE_ERROR`）。插件现在会在发请求前按模型能力改选档位，宿主仍拒绝时去掉档位重试一次，所以配 `off` 也安全（实际走 `low`，可能带少量思考 token）。

三件套缺一不可（否则 DSH 更新按 lockfile 回收目录，插件静默消失）：

1. `node_modules` 里建目录联接；
2. `package.json` 的 `dependencies` 写 `"link:<绝对路径，正斜杠>"`；
3. 在档案目录跑 `pnpm install` 落进 `pnpm-lock.yaml`。

前四个带 `scripts/install.mjs`（`--dry-run` / `--uninstall`），直接跑即可。`dsh-hide-context-rows` 是纯客户端插件，按它 README 的三步手动装，装完**必须重启宿主**（F5 不带新客户端插件）。

`dsh-command-guard` 0.2.0 起自带**删除白名单**：根目录临时产物被 `protected-depth` 拦住时，登记后逐条删除：

```powershell
node D:\ZCodeprojecttt\command-guard\adapters\dsh\scripts\allow.mjs add "D:\dshproject\_probe.mjs" --note "临时探查脚本"
Remove-Item -LiteralPath 'D:\dshproject\_probe.mjs' -ErrorAction Stop   # 一次一个目标
```

---

## 5. 装完的验证清单（缺一不算验过）

1. **宿主**：`plugin_manager list_plugins` → 无 `fiberPhase: failed` / `null`。
2. **补丁**：`Select-String -Path 'C:\Users\27096\.dsh\profiles\desktop\cordis.patch.yml' -Pattern 'id: doctor' -Context 0,1` → 禁用行还在。
3. **客户端**：看客户端 console → 无 `Failed to load plugins`、无重复注册。宿主 `active` 不代表客户端健康。
4. **整机**：正常重启 → 进程数正常、窗口标题正常、日志目录无新增崩溃记录。

---

## 6. 已知坑（操作纪律）

1. **peer 门禁先查后装**：不匹配会被直接拒绝。给 exemption 等于书面接受崩溃风险，非必要不给，优先找兼容旧版。
2. **pnpm 整树重链接会撞 Windows 文件锁**：`EPERM ... rename <pkg>_tmp_... -> <pkg>`，可能留下**空壳目录**；装/卸后确认包内有 `package.json` 与入口文件。
3. **`plugin_manager` 重写 `cordis.patch.yml`**：doctor 行、`insert:` 条目都可能被丢，操作后回查。
4. **`remove_bundle` 可能半完成**：bundle 已摘、依赖行仍在。手工收尾：改 `package.json` → 删目录 → 用 DSH 自带 pnpm 跑 `install --lockfile-only`。
5. **不要只看 `fiberPhase`**：UI 类插件要过客户端那一关。

---

## 7. 新机执行顺序

1. clone 第 4 节四个公开仓库到 `D:\dshproject\`（或改 `link:` 路径）。
2. 拉第 2.5 节的全部来源（`dsh-skills`、`vlkit`、`find-bgm`、`video-craft`、`video-shotcraft`、logisim 两个第三方来源），再按第 2.6 节装 `powershell7-routing` 与 `Guest.ps1` 等必带工具；junction 型技能用绝对路径建链接。
3. 装第 1 节 8 个 → 逐个确认 `active`。
4. 装第 2 节（按需）→ 同样逐个确认。
5. 装 `@linxin666/dsh-doctor`，**立刻**写 `disabled: true`。
6. 连第 4 节私有插件（`install.mjs` 或三件套）。
7. 跑第 5 节四步验证。
8. 收尾全局 `pnpm install`，确保 lockfile 与 `node_modules` 一致。

---

## 8. 插件与技能联动（改一处会连带什么）

依赖基本是单向的：**技能 → 工具/项目**，插件则多数与技能平行；真正会"一起坏"的是下面这些接缝。

| 起点 | 依赖 | 联动方式 | 改坏的后果 |
|---|---|---|---|
| 技能 `aliyun-vl` | 工具 `vlkit` | 技能里直接给 `python ~/.dsh/tools/vlkit/cli.py` 的命令 | 目录改名/迁移 → 技能里的命令全部失效 |
| 工具 `vlkit` | 本机凭据 | 解析顺序：`ALIYUN_DS_KEY`+`ALIYUN_DS_BASE_URL` → `ALIYUN_KEY_CSV` → `vlkit.local.json` → 默认路径 | 三层都缺 → 视觉/ASR 在第一步就 `FileNotFoundError` |
| 插件 `dsh-vision-router` | ——（兜底） | 与 `aliyun-vl` 平级，只在 vlkit 不可用时用其纯本地工具 | **不是依赖**，别为"统一"去拆它 |
| 技能 `video-craft` | 项目 `video-craft-kit` | junction 挂载；引用 `references/09-曲目参数.md`、`templates/验收脚本/*` | 项目目录移动 → 技能静默消失 |
| 技能 `video-craft` | 技能 `video-shotcraft`、`find-video-bgm` | 镜头卡/模板走 shotcraft；配乐识别走 find-bgm | 软引用，缺了仍能做片但要手动 |
| 技能 `find-video-bgm` | 工具 `find-bgm` | 技能里的复算命令直接跑 `find-bgm/*.py` | 目录改名 → 命令失效 |
| 插件 `dsh-command-guard` | 技能 `command-guard` + 白名单 JSON | 插件负责拦；技能写"被拦后怎么改"；白名单在 `~/.dsh/command-guard/delete-allowlist.json` | 插件换路径 → 技能里的命令路径过期（拒绝提示已改为自动取自身路径） |
| 插件 `dsh-ask-guard` | 全局提问规则 + `ptc-runtime.maxTimeoutMs` | 插件拦"预算不足的提问"；`maxTimeoutMs: 780000` 保证 720000 不被 clamp 回 10 分钟 | 补丁丢失 → 12 分钟预算永远给不出来 |
| 插件 `dsh-hide-context-rows` | 机制文档 + `check-client-selectors.mjs` | 文档解释「上下文注入行」来源；检查器验证 DOM 判据 | 判据改名 → 行重新出现，日志无异常 |
| 特性 `cot-translation`（内置） | `deepseek-account` 凭证 + 客户端 ui-chat | 官方实验包；patch 条目指定 provider 与目标语言；译文只加在渲染层 | 凭证失效或 patch 条目丢失 → 译文消失、退回原文，不报错 |
| 插件 `dsh-session-explorer` | 工具 `dsh-session-archaeology` | 前者做界面检索，后者直接解 zstd 读同一批会话 | 会话格式升级 → 两边同时失效；先修工具再修插件 |
| 插件 `dsh-dialogue-search` | DSH 客户端 `uiWorkspace` + `~/.dsh/storages/dialogue-search.sqlite` | 左侧「对话净搜」注册在 `sidebar.panellist`；跳转走 `uiWorkspace.openSession` | 该接口改名/移除 → 点结果无反应且不报错（0.3.1 修过一次） |
| 技能 `visual-verification-discipline` | 被 `video-craft`、`archify` 引用 | 视觉产物验收纪律 | 软引用 |

```
aliyun-vl ──> vlkit ──> 凭据(env / vlkit.local.json)
dsh-vision-router ····· 兜底（无依赖）

video-craft ──> video-craft-kit (git)
     ├─引用─> video-shotcraft ──> D:\dshproject\video-shotcraft (git)
     └─引用─> find-video-bgm ──> find-bgm (git)

logisim 技能(HJWqa) / logisim-classic-lab-workflow(Tebie888) ──> 工具(Tebie888)

dsh-command-guard ──> delete-allowlist.json ；command-guard 技能描述同一套规则
dsh-ask-guard ─────> ptc-runtime.maxTimeoutMs = 780000
dsh-hide-context-rows ──> ui-chat DOM 判据（check-client-selectors 校验）
dsh-session-explorer  ──> 会话文件（dsh-session-archaeology 也读）
```

**换路径时的连带清单**：改 `vlkit` → 同步 `aliyun-vl` 技能；移 `video-craft-kit` → 重建 junction；换 `find-bgm` → 同步 `find-video-bgm` 技能；动白名单位置 → 同步插件 config 与 `command-guard` 技能；调 `maxTimeoutMs` → 与 `ask-guard.minTimeoutMs` 一起看。

---

## 9. 文件位置

- 本文件：`docs/dsh-new-machine-plugins.md`（本机 `D:\dshproject\dsh-repair-plugins\docs\dsh-new-machine-plugins.md`）
- 配套维修清单：`docs/dsh-plugin-recheck-list.md`（本机同目录）
- 仓库：<https://github.com/Elysia-laoda/dsh-repair-plugins>
