# DSH 修理插件（dsh-repair-plugins）

三个**修补 DSH 体验缺口**的小插件，一个仓库管理。它们都不是通用工具，而是针对具体缺口的补丁：
装了就生效，卸了就恢复，不碰会话数据与模型输入。

实测基线：**DSH desktop `0.2.2-rc.5`**（Node ≥ 20）。MIT。

| 包 | 修的是什么缺口 | 类型 |
|---|---|---|
| [`dsh-ask-guard`](packages/dsh-ask-guard) | 提问会在用户看到之前被超时掐断 —— `ask_user_question` 自己没有超时参数，等待预算完全由外层 `run_code` 的 `timeoutMs` 决定（默认 120000 ms = 2 分钟） | 宿主插件（挂 `tools/pre-execute`） |
| [`dsh-hide-context-rows`](packages/dsh-hide-context-rows) | 对话流里每条 `上下文注入 · <producer>` 折叠行（`time-context` / `ptc-mode` 等），核心没有开关 | 纯客户端插件（只改渲染） |
| [`dsh-cot-translation-fallback`](packages/dsh-cot-translation-fallback) | 思考翻译的 provider 是单选、translator 没有回退：DeepSeek 登录态失效时整段思考只能显示原文，哪怕已经配好阿里云端点 | 宿主插件（包装 `translator.translate`） |

---

## 安装

两个插件都用 **link 三件套**装进档案（`%USERPROFILE%\.dsh\profiles\desktop`），缺一件升级时会被回收：

1. `node_modules` 里建目录联接（Junction）；
2. profile 的 `package.json` 写 `"<包名>": "link:<本仓库包目录的绝对路径>"`；
3. 在档案目录跑 `pnpm install` 落进 `pnpm-lock.yaml`。

### dsh-ask-guard

自带安装脚本（会备份 `package.json`、写 bundles、建联接、落 lockfile）：

```powershell
node packages/dsh-ask-guard/scripts/install.mjs --dry-run
node packages/dsh-ask-guard/scripts/install.mjs
node packages/dsh-ask-guard/scripts/uninstall.mjs
```

它还会要求在 profile 的 `cordis.patch.yml` 里把 `ptc-runtime` 的 `maxTimeoutMs` 抬到 780000 —— 否则 720000 的预算会被 clamp 回 10 分钟。

### dsh-hide-context-rows

手动三步（该包没有 install 脚本，故意保持最小）：

```yaml
# profile 的 cordis.patch.yml —— 必须走 insert 列表
- insert:
    - id: hide-context-rows
      name: dsh-hide-context-rows
      config: {}
```

> 不能写成顶层 `- id: … name: …`：那是「覆盖已有条目」的语法，目标 id 不存在时 Loader 只 warn 后静默跳过（2026-11-14 实际踩过）。

然后建联接、写 `link:` 依赖、`pnpm install`，**并重启 DSH**（客户端模块清单在宿主启动时生成，F5 刷新不带新客户端插件）。

### dsh-cot-translation-fallback

宿主插件，同样走 `insert` 行（见包内 README）。profile patch 是热加载的，保存后几秒内生效、不需要重启；
审计日志 `~/.dsh/logs/cot-translation-fallback.jsonl` 里的 `{"event":"ready",...}` 就是激活凭据。
本机安装时只建了联接并写入 `package.json` 依赖，`pnpm install` 留到下次例行安装时把 link 落进 lockfile。

---

## 验证

```powershell
# 1) ask-guard：拦截生效 + 审计在写
Get-Content "$env:USERPROFILE\.dsh\logs\ask-guard.jsonl" -Tail 3

# 2) hide-context-rows：页面自证（生效时）
#    document.documentElement.dataset.dshHcr === 'on'
#    或 DevTools 里看 <html data-dsh-hcr="on" data-dsh-hcr-count="N">
```

`dsh-hide-context-rows` 的判据是行内 `[data-context-source]` 与 `[data-disclosure-header]`，
**DSH 升级后可能改名**；改名后插件会静默失效（行重新出现，宿主日志照旧正常）。
可用本机工具快速核对：

```powershell
node C:\Users\27096\.dsh\tools\dsh-session-archaeology\check-client-selectors.mjs `
  dsh-client-ui-chat data-context-source data-disclosure-header ContextInjectionRow
```

---

## 文档

这两份清单是从本机实机验证里长出来的，跟插件一起维护：

| 文档 | 内容 |
|---|---|
| [新机插件安装清单](docs/dsh-new-machine-plugins.md) | 在一台新机器上装 DSH 插件：必装 9 个、推荐扩展、必须禁用的、私有 link 插件、验证四步、已知坑 |
| [插件故障与复检清单](docs/dsh-plugin-recheck-list.md) | 哪些插件会被 DSH 升级搞坏、怎么修、修复脚本在哪、升级后 5 分钟自检 |

两份都以 `DSH 0.2.2-rc.5` 为基线，版本号是 as-built 值。

---

## 目录

```
dsh-repair-plugins/
  packages/dsh-ask-guard/          提问预算闸门
    lib/index.js                   判定逻辑（tools/pre-execute）
    scripts/install.mjs            装/卸（三件套）
    cordis.patch.yml               loader entry + 默认 config
    tests/ e2e/                    单测与真运行时 e2e
  packages/dsh-hide-context-rows/  隐藏「上下文注入」行
    lib/index.js                   宿主半（空壳，写 activation breadcrumb）
    lib/client.js                  客户端半（CSS :has() + MutationObserver）
    cordis.patch.yml               loader entry（insert）
  packages/dsh-cot-translation-fallback/  思考翻译主备回退（DeepSeek 登录态 → 阿里云）
    lib/index.js                   包装 translator.translate + 会话内缓存复用
    tests/fallback.test.mjs        离线单测（15 项）
    README.md                      行为、配置、安装与实机验证记录
  docs/                            两份维护清单（新机安装 / 故障复检）
  zcode-tools/                     ZCode 时期 26 个通用脚本（ps7 / vm / screen / net / hardware / misc）
  scripts/check-docs-consistency.mjs   校验清单没把已清退插件当"建议安装"
```

改了 `docs/` 里任何一份清单后跑一次：

```powershell
node scripts/check-docs-consistency.mjs
```

规则是**硬禁令**：`RETIRED`/`BANNED` 数组里列出的插件（已卸载、或明确不装的）在清单文档里**一个字都不许出现**——用户口径是"不装的直接不写"，所以不给"已移除"这种豁免。退出码非 0 即有问题，输出会点名文件和行号。

---

## 两个已知边界

- **ask-guard 只看得到经过 DSH 工具层的调用**；原生（非 PTC）模式提问会直接阻塞，不受它管辖。
- **hide-context-rows 只改渲染**：轨迹页、会话事件、发给模型的内容都不变。副作用是同一 DOM 判据画出的其他行（如「工具已更新」「跨会话召回」）也可能被一并隐藏；要收窄可以在 `client.js` 里按 producer 名过滤。

---

## English

Two small repair plugins for [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness) (DSH), tested on `0.2.2-rc.5`:

- **dsh-ask-guard** — enforces that an `ask_user_question` request carries a full 12-minute `run_code` budget (`timeoutMs: 720000`); otherwise it rejects the call at `tools/pre-execute`. Without it, questions are cancelled by the default 2-minute run timeout before the user ever sees them.
- **dsh-cot-translation-fallback** — wraps the reasoning translator so that when the DeepSeek account route fails (expired login, quota, request failure), the same fragment is translated through the configured Aliyun OpenAI-compatible provider; results reuse the translator's own session cache.
- **dsh-hide-context-rows** — a client-only plugin that hides the `上下文注入 · <producer>` disclosure rows from the chat transcript (DSH renders injected runtime context as visible rows with no setting to turn them off). Rendering only: trajectory view, session events and model input are untouched.

Install: link-based (junction in the profile's `node_modules` + `link:` dependency + `pnpm install`); `dsh-ask-guard` ships `scripts/install.mjs`. `dsh-hide-context-rows` must be registered through an `insert:` entry and requires a host restart.

MIT licensed.
