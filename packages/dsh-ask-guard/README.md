# dsh-ask-guard

DSH 的**提问闸门**：只要一次 `run_code` 里会调用 `ask_user_question`，这次调用就必须带满
12 分钟等待预算（`timeoutMs: 720000`）；否则在 `tools/pre-execute` 上直接拒绝，并给出改法。

做法照抄防删库哨兵（dsh-command-guard）：同一个 `tools/pre-execute` waterfall、同样的"失败开放、
只搬运判定、每次都审计"三条纪律。

---

## 为什么需要它

`ask_user_question` **自己没有超时参数**。在 PTC（run_code）模式下，它能等多久完全由外层
`run_code` 的 `timeoutMs` 决定：

| 情况 | 提问实际能等多久 |
| --- | --- |
| `run_code({ code })`（没写 timeoutMs） | 120000 ms = **2 分钟** |
| `run_code({ code, timeoutMs: 600000 })` | 10 分钟（旧上限） |
| `run_code({ code, timeoutMs: 720000 })` | 12 分钟（需要先把上限抬到 ≥ 720000） |

默认值一生效，用户还没看到问题，提问就已经被运行超时取消了 —— 这就是"强调了八百次 12 分钟、
结果还是没遵守"的成因：不是模型不想等，是调用语法里根本没写预算。

另外，`ptc-runtime` 的 `maxTimeoutMs` 出厂默认是 `600000`（10 分钟），写 720000 会被
`clampTimeout` 静默压回 10 分钟。所以本插件要和档案里的这一行配置一起用：

```yaml
- id: ptc-runtime
  name: "@deepseek-ai/dsh-ptc-runtime-node"
  config:
    timeoutMs: 120000
    maxTimeoutMs: 780000   # 12 分钟提问 + 1 分钟余量
```

## 它拦什么

两道闸，**都只是检测语法，不改写调用**：

1. **run_code 级**：程序文本里出现**调用形状**的工具名 —— `tools.ask_user_question`、
   `ask_user_question(`、或 `"ask_user_question"` / `'ask_user_question'` 引号字面量 ——
   而本次 `timeoutMs` 不足 `minTimeoutMs` → 拒绝，提示改成 `timeoutMs: 720000`。
   散文里只是提到这个名字（注释、文档、返回值里的裸词）不算调用，不拦。
2. **提问级**（防彻底拼名绕过）：任何一次 `ask_user_question`，如果它的父级 `run_code` 记录的
   预算不足 12 分钟 → 拒绝。

不拦的情况：

- 原生模式（没有 `run_code` 父级）的提问 —— 那个形态会一直阻塞到用户作答，本身没有超时问题；
- 程序里写了解释标记 `ask-guard:off`（例如要写入一段包含调用形状的文档/测试）；
- `mode: advise`（只记审计不拦）。

拒绝时返回的就是 DSH 的 `{ kind: 'deny', reason }`，模型会看到中文原因与改法。

## 安装

```powershell
node scripts/install.mjs              # 建目录联接 + 写 bundles/dependencies + pnpm install
# 然后把上面的 ptc-runtime 配置片段加到档案的 cordis.patch.yml
```

装完**完全退出并重开 DSH**：插件与 `maxTimeoutMs` 都在启动时装载。

卸载：

```powershell
node scripts/uninstall.mjs
```

## 配置

写在包的 `cordis.patch.yml`（或档案补丁里按 id 覆盖）：

| 键 | 默认 | 说明 |
| --- | --- | --- |
| `minTimeoutMs` | `720000` | 提问至少能等这么久，不足即拒 |
| `defaultRunTimeoutMs` | `120000` | run_code 不写 timeoutMs 时它实际拿到的预算（与 ptc-runtime 默认值保持一致） |
| `codeTools` | `['run_code']` | 哪些工具的参数里带代码 |
| `mode` | `enforce` | `advise` 只审计不拦 |
| `auditFile` | `<DSH_HOME>/logs/ask-guard.jsonl` | 审计流水，allow 也记 |

## 验证

```powershell
npm test          # 14 项单测：预算判定、嵌套拦截、清理、逃生标记、advise
node e2e/run.mjs  # 真 cordis 容器里用真 waterfall 派发，11 项断言
```

活体探针（装好重启后可直接在会话里试）：

```ts
// 应当被拒：调用形状出现在死代码里，且没写预算
if (false) { await tools.ask_user_question({ questions: [] }) }
return 'probe'
```

## 已知边界

- 只认字面量工具名；动态拼名（`'ask_user_' + 'question'`）由第二道闸兜底，报错位置在子调用上。
- 12 分钟是**整个 run_code 的死线**：程序里先做别的事会吃掉预算。要问 12 分钟，就别在同一段程序里先跑长任务。
- 原生预设（非 PTC）不走 run_code，本闸门不介入；那个形态的提问本来就不超时。
- 子代理若在原生模式里提问，同样不受本闸门约束。
