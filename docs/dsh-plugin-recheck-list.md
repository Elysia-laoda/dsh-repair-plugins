# DSH 插件故障与复检清单

基线：**DSH `0.2.2-rc.5`**，档案 `desktop`（2026-11-27 复核）。
取证方式：486 个会话全量解压建索引（`C:\Users\27096\.dsh\sessions`，481 个 zstd / 184 MB）+ 5 个子代理读原文；脚本路径均以 `Test-Path` 实核。
配套安装清单：[新机插件清单](./dsh-new-machine-plugins.md)。

---

## 0. 速览

| 档位 | 数量 | 含义 |
|---|---|---|
| **A · 每次升级必查** | 4 | 已确认因 DSH 升级断过，复发条件仍在 |
| **B · 坏过，会复发** | 4 | 一次性或靠上游修好，升级仍可能再踩 |
| **当前仍坏着** | 0 | 坏的（`dsh-live-canvas`）与反复坏的（`dsh-config-manager`）已于 2026-12-06 移除 |
| **已卸载** | 8 | `dsh-win32`、`dsh-memory-eternal`、`@goodandready/dsh-vision-bridge`，以及 2026-12-06 用量清退的 5 项（见第 3 节） |
| **排除 · 不必再查** | 20 | 开发工作或纯关键词噪音 |

---

## 1. A 档：每次升级后必查（4 个）

| 插件 | 坏过 | 最近 | 失效表现 | 修复位置 | 持久化 |
|---|---|---|---|---|---|
| **`dsh-session-explorer`** | 2 次 | 2026-11-19 | 静默失效：`sessionPersistence.inspect` 改成句柄式；客户端 `sessions.open` 改成 `uiWorkspace.openSession`。界面只表现为「搜不到 / 点了没反应」 | `D:\dshproject\.tmp\patch-explorer.mjs`、`patch-explorer2.mjs`、`patch-explorer3.mjs`；回填 `explorer-backfill.mjs`；核验 `explorer-verify.mjs` | ⚠️ 补丁打在 `node_modules` 内，**任何 plugin add/update 都被覆盖**（它坏第二次就是这个原因） |
| **`dsh-command-guard`** | 1 次 | 2026-10-23 | pnpm 按 lockfile 回收 `node_modules`，包被删而 `bundles` 注册还在 → 加载器静默跳过 | `D:\ZCodeprojecttt\command-guard\adapters\dsh\scripts\install.mjs`（Junction + bundles + `link:` + 落 lockfile） | ✅ 已固化 |
| **`dsh-whisper-whale`** | 1 次 | 2026-10-23 | 同一刀：右下角小鲸鱼消失 | `D:\dshproject\whale-whisper\dsh\scripts\install.mjs` | ✅ 已固化 |
| **`@linxin666/dsh-doctor`** | 反复 | 2026-10-19 | 注入 pre-0.1.7 的客户端服务 `settingsScope` → 永久 pending → 客户端**整页起不来** | 只能靠 `cordis.patch.yml` 的 `- id: doctor` + `disabled: true` | ❌ 靠 patch 行，会被重写丢掉，装/卸后必须回查 |

**A 档共同点**：坏时大多**不报错** —— 插件列表里看不到，或只在客户端整页失败时才暴露。判据不能只看 `fiberPhase`。

### 客户端型插件的专项复检（`dsh-hide-context-rows` 这一类）

纯客户端插件**没有 `fiberPhase` 可看**，宿主半是空壳，上面的判据对它无效。四步查：

1. **页面自证**：生效时 `<html data-dsh-hcr="on" data-dsh-hcr-count="N">`；属性缺失＝客户端半没加载。
2. **选择器是否还在**：属性在但行又出现 → DOM 判据改名了。用现成工具查当前运行时：
   ```powershell
   node C:\Users\27096\.dsh\tools\dsh-session-archaeology\check-client-selectors.mjs `
     dsh-client-ui-chat data-context-source data-disclosure-header ContextInjectionRow
   ```
   全 ✓ 说明判据在；有 ✗ 就按新 DOM 改 `lib/client.js`。
3. **profile 装配**：`cordis.patch.yml` 的 `insert:` 下是否还有 `hide-context-rows`；`node_modules\dsh-hide-context-rows` 联接是否被回收。
4. **必须重启宿主**：客户端模块清单在宿主启动时生成，**F5 刷新不带新插件**（2026-11-14 实测）。

---

## 2. B 档：坏过、仍有复发条件（6 个）

| 插件 | 症状 | 现状 |
|---|---|---|
| `dsh-mnemon` | 0.1.7 移除 `settings.register` 后宿主 `TypeError`、4 个 sub-entry 卡 pending | 上游 0.5.15 修好，现 0.5.48 |
| `@tt-a1i/archify-dsh` | pnpm 撞文件锁 `EPERM: rename ..._tmp_ -> archify-dsh`，留下**空壳目录**（有目录、无 `package.json`） | 现 1.1.0 正常；靠「空壳判定」发现。**每次 `plugin_manager` 改动都可能复现**，装完要确认它有 `package.json` |
| **`dsh-hide-context-rows`** | 依赖 3 个内部细节：`__ModuleLoader__.load`、`[data-disclosure-header]`、`[data-context-source]`；任一改名即**静默失效**（行重新出现，而宿主面包屑 `~/.dsh/logs/hide-context-rows.log` 照旧写 `applied`，从日志看不出坏） | 已进仓库 [dsh-repair-plugins](https://github.com/Elysia-laoda/dsh-repair-plugins)（`packages/dsh-hide-context-rows`）；2026-11-27 核对 0.2.2-rc.5 的 ui-chat bundle，5 个判据全在 |
| **思考过程翻译（内置特性）** | 官方实验包 `@deepseek-ai/dsh-experimental-cot-translation-bundle`，靠 profile patch 的 `cot-translation` 条目启用（本机 `provider: deepseek-account`、`targetLanguage: zh-CN`）。与 hide-context-rows 同属**对话渲染层**：条目被重写/变体改名/provider 凭证失效时，译文消失或退回原文，**不报错** | 升级后按第 6 节第 8 步验：patch 条目在不在 + 思考块展开是否仍有中文译文 |

---

## 3. 当前状态（2026-12-06 实测）

**已按用量清退 5 个插件 + 1 个 MCP**（判据：解压全部 587 个会话，统计原生 `tool/call` 与 PTC 里的 `tools.xxx(` 真实调用点，再叠加插件磁盘产物与日志）：

| 插件 | 版本 | 实测用量 | 清退理由 |
|---|---|---|---|
| `dsh-univer-office` | 0.6.2 | 10 次 / 1 会话（10-09 后无） | 168 MB，性价比最差；Office 改用内置 `office-*` kit |
| `dsh-config-manager` | 0.13.0 | 加载失败 | `js-yaml` 导出名漂移（`NOT_RESOLVED`）**再次复现**，且功能可由手工拷档案替代 |
| `@goodandready/dsh-live-canvas` | 0.2.42 | 6 次 / 1 会话 | 每次都报 `Cannot read properties of undefined (reading 'validate')`，上游未修 |
| `@nanmicoder/dsh-agent-teams` | 0.1.32 | **0 次** | 同类需求一直用 `subagent`（371 次） |
| `@sunjuntao/dsh-prompt-library` | 1.0.0 | 0 次（数据 10-19 后未写） | 两个月没动过 |
| Logisim MCP（`mcp-logisim-classic-lab`） | 2026-11-25 接入 | **0 次** | 工具定义在约 30 个会话里可见但从未被调用；技能保留，需要时按备份恢复 |

回滚点：`~/.dsh/backup/plugin-removal-20261206/`（`package.json` + `pnpm-lock.yaml` + `cordis.patch.yml` 三件，拷回后 `pnpm install`）。loader 条目数 251 → 245，`node_modules` 约 335 MB → 127 MB。

**保留但用量低**：`dsh-strata`（0.12.1，纯滚动条地图，无落盘/无调用，按用户要求保留）、`@wxg-prc-cpg/browser-skill-dsh-plugin`（24 次 / 1 会话，体积仅 0.15 MB）。

> **`config-manager` 的修法仍留在下面存档**——如果哪天要装回来，同一个坑会再犯一次。

| 插件 | 版本 | 状态 | 说明 |
|---|---|---|---|
| `dsh-config-manager`（已卸载，存档） | 0.13.0 | ❌ 复现失败 | 根因：它声明 `js-yaml ^5.4.1`，而档案 hoist 的是 `4.3.2`（缺 `NOT_RESOLVED`）。曾用外科式修法：把 `js-yaml@5.4.3` 装进 `node_modules\dsh-config-manager\node_modules\js-yaml`，重启后 import 通过；但 2026-12-06 复核又坏，说明该修法不耐升级 |

**已卸载（更早）**：`dsh-win32`（peer 之外还和核心的 `subprocess` 服务重名，任何版本都起不来）、`dsh-memory-eternal`（`settings.register` 已移除）、`@goodandready/dsh-vision-bridge`（抢注 `vision_ground`，与 vision-router 冲突）。

---

## 4. 修复脚本索引（可直接重跑）

| 脚本 / 位置 | 用途 | 何时跑 |
|---|---|---|
| `D:\ZCodeprojecttt\command-guard\adapters\dsh\scripts\install.mjs` | 三件套装回 command-guard | 升级后 `node_modules\dsh-command-guard` 不存在 |
| `D:\dshproject\whale-whisper\dsh\scripts\install.mjs` | 三件套装回挂件 | 小鲸鱼消失 |
| `D:\dshproject\dsh-creativity-nudge\scripts\install.mjs` | 创意提醒插件装卸 | 需要时 |
| `D:\dshproject\dsh-repair-plugins\packages\dsh-ask-guard\scripts\install.mjs` | 提问闸门 + `maxTimeoutMs` 补丁 | 升级后 patch 里 780000 那段丢了 |
| `D:\dshproject\dsh-repair-plugins\packages\dsh-hide-context-rows\` | 客户端隐藏插件（无安装脚本，按 README 三步） | 上下文注入行重新出现时 |
| `D:\dshproject\dsh-borrow-library\scripts\install.mjs` | 借鉴库面板（当前未装） | 重装宿主后 preset 清单会腐坏 |
| `D:\dshproject\.tmp\patch-explorer*.mjs` + `explorer-backfill.mjs` + `explorer-verify.mjs` | session-explorer 的 node_modules 补丁 | **每次 plugin add/update 后** |
| `C:\Users\27096\.dsh\profiles\desktop\cordis.patch.yml` 的 `- id: doctor / disabled: true` | 压制 doctor | **每次 plugin add/update 后**回查 |
| `D:\ZCodeprojecttt\command-guard\adapters\dsh\scripts\allow.mjs` | 删除白名单：登记临时产物后逐条删 | 被 `protected-depth` 拦住时（一次一个目标） |

> 本地私有插件唯一安全装法是三件套：目录联接 + `dependencies` 写 `link:<绝对路径>` + 跑 `pnpm install` 落 lockfile。只做前两步，升级时会被回收。

---

## 5. 判据：真信号词 vs 噪音

**真信号词**（按词反查比按插件名正查准得多）：
`is not a function`、`failed to import`、`Failed to load plugins`、`skipping profile bundle`、`EPERM`、`静默消失`、`did not activate`、`no loader row`。

**三个已确认的噪音源**：

1. **插件清单与 loader 全量快照**：几乎每个会话都有，任何插件名都会命中。
2. **`dsh-mnemon` 的自我注入串** `[dsh-mnemon:delegated review]`：486 个会话里 225 个含它，按命中数排序会把 mnemon 误判成头号故障（79 次）。
3. **同一条报错串被反复匹配**：`dsh-win32 incompatible ... grant exemption` 让 cost-meter / update-checker / upstream-radar / better-sidebar 的「命中」全是假的。

**结论**：命中数只能排候选，不能当故障次数；判「该删未删」也必须回会话看动机。

---

## 6. 升级后 5 分钟自检

```powershell
$d = "$env:USERPROFILE\.dsh\profiles\desktop"

# 1) 五个私有插件的三件套是否被回收
'node_modules\dsh-command-guard','node_modules\dsh-whisper-whale','node_modules\dsh-creativity-nudge',
'node_modules\dsh-ask-guard','node_modules\dsh-hide-context-rows' |
  ForEach-Object { "{0,-42} {1}" -f $_, (Test-Path (Join-Path $d $_)) }

# 2) doctor 保命行还在吗
Select-String -Path "$d\cordis.patch.yml" -Pattern 'id: doctor' -Context 0,1

# 3) session-explorer 补丁是否被覆盖（两个都应 True）
Select-String -Path "$d\node_modules\dsh-session-explorer\lib\index.js" -Pattern 'canReadSession' -Quiet
Select-String -Path "$d\node_modules\dsh-session-explorer\lib\client.js" -Pattern 'uiWorkspace' -Quiet

# 4) 空壳判定（EPERM 残骸）
'node_modules\@tt-a1i\archify-dsh','node_modules\dshmarket' |
  ForEach-Object { "{0,-42} package.json={1}" -f $_, (Test-Path (Join-Path $d "$_\package.json")) }

# 5) 客户端型插件判据
node C:\Users\27096\.dsh\tools\dsh-session-archaeology\check-client-selectors.mjs `
  dsh-client-ui-chat data-context-source data-disclosure-header ContextInjectionRow

# 6) 客户端插件的宿主半是否激活（没有新行 = 插件根本没加载）
Get-Content "$env:USERPROFILE\.dsh\logs\hide-context-rows.log" -Tail 1

# 7) junction 型技能与视觉工具是否还在
'C:\Users\27096\.dsh\skills\video-craft','C:\Users\27096\.dsh\skills\video-shotcraft',
'C:\Users\27096\.dsh\tools\vlkit\cli.py','C:\Users\27096\.dsh\skills\aliyun-vl\SKILL.md' |
  ForEach-Object { "{0,-52} {1}" -f $_, (Test-Path $_) }

# 8) 思考过程翻译的启用条目是否还在（译文消失通常就是它被丢了）
Select-String -Path "$d\cordis.patch.yml" -Pattern 'cot-translation' -Context 0,4
```

第 6 步在 GUI 里做：`plugin_manager list_plugins` 扫 `fiberPhase: failed` / `null`，并看客户端 console 有无 `Failed to load plugins`。

---

## 7. 排除：不必再查（20 个）

**是开发工作，不是故障**：`dsh-creativity-nudge`、`dsh-borrow-library`、`dsh-blender-plugin`、`dsh-ask-guard`、`dsh-android-porting`（运行时补丁集，不是插件）；`dsh-mobile-android` 根本不是 DSH 插件（Android Gradle 脚手架）。

**纯噪音，无故障证据**：`dsh-context`、`dsh-strata`、`dsh-cost-meter`、`dsh-update-checker`、`upstream-radar`、`dsh-taskboard`、`dshmarket`、`dsh-vision-router`、`dsh-notify-me`、`dsh-free-search`、`dsh-better-sidebar`、`dsh-easyrewrite`、`@liustack/modsearch`。

> `dsh-univer-office` 原本也在这条噪音名单里；2026-12-06 已按用量清退，不再需要复检（见第 3 节）。

其中两条单独记：
- `@wxg-prc-cpg/browser-skill-dsh-plugin` 一直 active，坏的是外部 **`bsk` CLI 不在 PATH** —— 归因错了会白追 DSH 版本。
- `dsh-vision-router` 唯一一次不兼容是别人撞它：`@goodandready/dsh-vision-bridge` 抢注 `vision_ground`，已卸 bridge。

---

## 8. 工具、技能与取证位置

| 位置 | 内容 |
|---|---|
| `C:\Users\27096\.dsh\tools\dsh-session-archaeology\build-session-index.mjs` | 全量会话索引器（升级后重跑刷新证据） |
| `C:\Users\27096\.dsh\tools\dsh-session-archaeology\read-session.mjs` | 单会话读取器：`node read-session.mjs <sid> [--grep re] [--max N]` |
| `C:\Users\27096\.dsh\tools\dsh-session-archaeology\make-worklists.mjs` | 按插件切子代理工单 |
| `C:\Users\27096\.dsh\tools\dsh-session-archaeology\check-client-selectors.mjs` | 查 asar 里客户端插件的 DOM/模块判据是否还在 |
| `~/.dsh/skills/aliyun-vl/` + `~/.dsh/tools/vlkit/` | **视觉默认路径**：百炼 `qwen3-vl`（看图/OCR/批量）与 ASR；Vision Router 只兜底。技能源 [dsh-skills](https://github.com/Elysia-laoda/dsh-skills)，工具源 [vlkit](https://github.com/Elysia-laoda/vlkit) |
| `~/.dsh/skills/video-craft` → `D:\dshproject\video-craft-kit` | 视频制作/拆解统一入口（**junction 技能**；源 [Elysia-laoda/video-craft](https://github.com/Elysia-laoda/video-craft)） |
| `~/.dsh/skills/video-shotcraft` → `D:\dshproject\video-shotcraft` | 产品片、镜头卡、Ink Press 模板（**junction 技能**；源为第三方 [Vincentwei1021/video-shotcraft](https://github.com/Vincentwei1021/video-shotcraft)） |
| `~/.dsh/skills/find-video-bgm/` + `~/.dsh/tools/find-bgm/` | BGM 识别与音频比对。技能源 [dsh-skills](https://github.com/Elysia-laoda/dsh-skills)，工具源 [find-bgm](https://github.com/Elysia-laoda/find-bgm) |
| `~/.dsh/skills/logisim/`、`logisim-classic-lab-workflow/` + `~/.dsh/tools/logisim-classic-lab-tools/` | 无 GUI 读写/渲染/仿真 `.circ`。技能分别来自第三方 [HJWqa/Logisim-SKILL](https://github.com/HJWqa/Logisim-SKILL) 与 [Tebie888/logisim-classic-lab-tools](https://github.com/Tebie888/logisim-classic-lab-tools)；工具即上游克隆 |
| `~/.dsh/tools/dsh-session-archaeology\zc-read.mjs` / `zc-search.mjs` | 读/搜 ZCode 会话（`~/.zcode/cli/db/db.sqlite`，122 会话）—— 查远古工具与历史决策 |
| `C:\Users\27096\bin\powershell*` + `tools\psshim\Test-SelfRoute.ps1` | PS5→PS7 垫片与验收探针；换机或 PS7 升级后跑一次（应报 `engine=Core`） |
| `C:\Users\27096\Documents\WindowsPowerShell\Microsoft.PowerShell_profile.ps1` | 5.1 profile 路由器；`$__r7Roots` 写死 `D:\ZCodeprojecttt`，换工作区目录必须改 |
| `C:\Users\27096\.dsh\command-guard\delete-allowlist.json` | 删除白名单（用完即空，挂起时在此看原因） |
| `D:\ZCodeprojecttt\command-guard\logs\audit.jsonl` | 闸门审计流水（`rule: allowlist` / `integrity` 都在这里） |

> **技能类不随 DSH 升级坏**（纯 Markdown，没有加载器契约）。真正会坏的是两类：
> ① **junction 型技能**（`video-craft`、`video-shotcraft`）—— 目标目录被移走/改名后，技能静默消失；
> ② 技能依赖的本地工具（`vlkit`、`find-bgm`、`logisim-classic-lab-tools`）—— 迁移机器时最容易漏。
> 升级/换机后各跑一次 `Test-Path` 即可，见新机清单第 2.5 节。

> 本清单的原始中间件（会话索引 JSON、工单、探针脚本）已在 2026-11-24 第二轮清扫中删除，需要时用上面的索引器重跑。

---

## 9. 文件位置

- 本文件：`docs/dsh-plugin-recheck-list.md`（本机 `D:\dshproject\dsh-repair-plugins\docs\dsh-plugin-recheck-list.md`）
- 配套安装清单：`docs/dsh-new-machine-plugins.md`（本机同目录）
- 仓库：<https://github.com/Elysia-laoda/dsh-repair-plugins>
