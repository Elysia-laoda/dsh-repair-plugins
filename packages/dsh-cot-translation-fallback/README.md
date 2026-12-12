# dsh-cot-translation-fallback

给「思考过程翻译」（`@deepseek-ai/dsh-experimental-cot-translation-bundle`）加一条主备回退链：
默认走 DeepSeek 账号（登录态）；登录态失效时，同一次翻译自动改用已经配置好的阿里云
OpenAI 兼容端点（`llm-pi-ai` 的 `ali` provider），对客户端与 UI 完全透明。

## 前置条件：至少要两条可用的翻译通路

**这是独立插件，但它是"多 API"型部件 —— 只有一条通路时它不会带来任何收益**，装了也只是原样透传。

必须同时具备：

1. **主路由**：思考翻译当前选的那个 provider 真在 `primary` 列表里（默认 `deepseek-account`），也就是本机登录态/额度可用过；
2. **回退路由**：`llm-pi-ai` 里配好 `ali`（或你改成的目标）provider，且该模型真能返回文本；
3. 两者**语义等价**才算"回退"：都只做翻译、不改写内容。

只有一条通路时，请直接用 DSH 自带的 provider 单选，不要装这个插件。
这也是它没有发布成独立仓库、而是放在本仓库 `packages/` 下的原因：它依附于一台已经配好多 provider 的机器。

## 为什么需要它

思考翻译的 provider 是单选（`bing` / `google` / `deepseek-account` / `deepseek-official`），
translator 自身不含回退。账号 token 过期、未登录或额度用尽时，整段思考只能显示原文，
即使本机已经配好了可用的阿里云端点。

插件只做一件事：包装 `ctx.translator.translate`。主路由失败 → 用 `ctx.llm` 走阿里路由；
其余（匿名路由、输入超限、会话存储错误、调用方取消）原样透传。

## 行为

| 场景 | 行为 |
| --- | --- |
| 主路由（`deepseek-account`）成功 | 直接返回，不产生额外请求 |
| 主路由抛 `TRANSLATION_UNAVAILABLE` / `HTTP_ERROR` / `REQUEST_FAILED` / `INVALID_RESPONSE` | 改用回退路由 |
| 主路由超时 | 默认不回退（`fallbackOnTimeout: false`），避免把一次慢请求放大成两次 |
| `TEXT_LIMIT` / `RESPONSE_LIMIT` / `SESSION_REQUIRED` / `SESSION_INACTIVE` / `STORAGE_ERROR` | 原样抛出，不回退 |
| 调用方已取消 | 原样抛出，不回退 |
| 非 `primary` 里列出的 provider | 原样透传 |
| 配置的思考档位该模型没声明 | 发请求前按模型能力改选（`off → minimal → low → …`）；宿主仍拒绝就去掉档位重试一次 |
| 回退请求自身失败（模型 / 额度 / 网络） | 原样抛出真实错误，**不重试**；不会被 `translator.storage` 的掩码变成 `TRANSLATION_STORAGE_ERROR` |
| 会话记录写不进去（真正的存储故障） | 退化为无缓存直译并记 `fallback-no-cache`，译文照常返回 |

回退请求：

- 走 `ctx.llm.prepareCall({ provider, model, reasoningEffort, maxTokens })`，默认
  `ali / deepseek-v4.1-flash-1017 / off`；
- 提示词与宿主 DeepSeek 路由同一语义（只翻译、不执行原文里的请求、保留 Markdown）；
- 译文沿用 `translator` 自己的会话内存储（`plugin:translator/request` + `plugin:translator/result`，
  `provider` 记为回退目标），重开思考时命中缓存，不重复付费。

失败冷却：主路由失败后 `retryPrimaryAfterMs`（默认 120s）内不再尝试主路由，
展开一次思考会被切成多段，冷却避免每段都先撞一次失效的登录态。

## 配置（`cordis.patch.yml`）

```yaml
- insert:
    - id: cot-translation-fallback
      name: dsh-cot-translation-fallback
      config:
        enabled: true
        provider: ali
        model: deepseek-v4.1-flash-1017
        reasoningEffort: 'off'
        maxTokens: 8192
        retryPrimaryAfterMs: 120000
```

| 字段 | 默认 | 说明 |
| --- | --- | --- |
| `enabled` | `true` | 总开关 |
| `primary` | `['deepseek-account']` | 需要回退的主路由 |
| `provider` / `model` | `ali` / `deepseek-v4.1-flash-1017` | 回退目标（必须已在 `llm-pi-ai` 里配置） |
| `reasoningEffort` | `off` | 回退请求的思考档位；`null` 表示不下发。**该模型没声明这个档位时插件自动改选**（`off → minimal → low → medium → …` 里第一个被声明的），因为宿主 `prepareCall` 不做夹取、直接抛 `UNSUPPORTED_REASONING_EFFORT` |
| `maxTokens` / `timeoutMs` | `8192` / `60000` | 回退请求预算 |
| `retryPrimaryAfterMs` | `120000` | 主路由失败后的冷却；`0` = 每次都先试主路由 |
| `fallbackOnTimeout` | `false` | 主路由超时是否也回退 |
| `forceFallback` | `false` | 诊断用：跳过主路由，强制回退 |
| `auditFile` | `<DSH_HOME>/logs/cot-translation-fallback.jsonl` | 审计日志；空字符串用默认位置 |
| `diagnose` | `null` | 诊断用：激活后自动跑一次翻译并记录结果（`text` / `targetLanguage` / `provider` / `sessionId` / `delayMs`） |

## 安装（本机现有档案）

1. 链接进 profile：

   ```powershell
   cmd /c mklink /J "$env:USERPROFILE\.dsh\profiles\desktop\node_modules\dsh-cot-translation-fallback" "D:\dshproject\dsh-repair-plugins\packages\dsh-cot-translation-fallback"
   ```

2. `profiles/desktop/package.json` 的 `dependencies` 增加
   `"dsh-cot-translation-fallback": "link:D:/dshproject/dsh-repair-plugins/packages/dsh-cot-translation-fallback"`
   （`pnpm install` 重建 node_modules 时依赖这条记录恢复链接）。

3. 在 `profiles/desktop/cordis.patch.yml` 末尾追加上面的 `insert` 行。
   该文件被宿主热加载；保存后几秒内插件激活，审计日志出现 `{"event":"ready",...}`。

## 验证记录（2026-12-12 夜：修「回退了但没译出来」）

现场症状：思考块仍显示原文，审计日志里每次都是这一对：

```json
{"event":"fallback-no-cache","code":"TRANSLATION_STORAGE_ERROR"}
{"event":"fallback-failed","code":"UNSUPPORTED_REASONING_EFFORT","message":"provider \"ali\" model \"deepseek-v4.1-flash-1017\" does not support reasoning effort \"off\""}
```

两个现象同一个根因：`ali` 的 `deepseek-v4.1-flash-1017` 只声明 `low/medium/high`，
宿主 `prepareCall` 对未声明的档位**不做夹取、直接拒绝**，请求根本没发出去；
`translator.storage` 又把操作里的真实错误统一掩成 `TRANSLATION_STORAGE_ERROR`，
于是看起来像"存储坏了"，实际是档位配置和模型能力不一致。

修法（`lib/index.js`）：

1. `pickReasoningEffort`：借 `prepareCall` 的 `configure(controls, modelInfo)` 回调，
   在宿主校验前把档位换成该模型真正声明的那一档；
2. 宿主仍拒绝 `UNSUPPORTED_REASONING_EFFORT` 时，去掉档位重试一次（审计 `effort-dropped`）；
3. `translateFallback` 记住回退请求自身的失败并原样上抛，不再误当成"存储坏了"重试；
4. 结果写盘失败只记 `result-not-stored`，不丢弃已经拿到的译文；
5. 热加载不再叠包装：`apply` 先把实例上的旧层剥干净（`INNER` 标记追溯，旧版本没有标记时
   从 `Translator.prototype` 取回宿主方法），再用新配置装一层 —— 否则旧层压在最上面，
   `forceFallback` / `diagnose` 这类开关会一直生效，每层还多跑一次主路由。

实机验证（web profile，`patchReload: live`，未重启）：

```json
{"event":"ready","provider":"ali","model":"deepseek-v4.1-flash-1017","forceFallback":true}
{"event":"fallback-ok","ms":1285,"chars":18}
{"event":"diagnose","ok":true,"ms":1287,"chars":18,"preview":"智能体正在检查 cot 翻译回退链。"}
```

同轮 UI 的三段真实思考（164 / 253 / 226 字符）也各自 `fallback-ok`（90 / 143 / 111 字符），
且不再出现任何 `TRANSLATION_STORAGE_ERROR`。

带 `sessionId` 复核（真走主路由，不强制）：

```json
{"event":"rewrapped","layers":1,"stale":false}
{"event":"fallback","from":"deepseek-account","reason":"primary-failed","code":"TRANSLATION_UNAVAILABLE","chars":47}
{"event":"fallback-ok","ms":1771,"chars":11}
{"event":"diagnose","ok":true,"ms":1796,"chars":11,"preview":"检查热重载后的回退链。"}
```

单测 `node --test tests/fallback.test.mjs`：22 项全过。

## 验证记录（2026-12-06）

- 单测：`node --test tests/fallback.test.mjs`，15 项全部通过（主路由成功 / 登录态失败回退 /
  超时策略 / 冷却 / 存储缓存 / 取消 / 非文本输出 / 审计 / 诊断模式）。
- 实机：本机 DeepSeek 账号路由当时返回 `TRANSLATION_REQUEST_FAILED`，回退链按预期接管：

  ```json
  {"event":"fallback","from":"deepseek-account","reason":"primary-failed","code":"TRANSLATION_REQUEST_FAILED","chars":84}
  {"event":"fallback-ok","ms":1633,"chars":35}
  ```

  诊断请求（57 字符英文）得到 `"该代理正在检查 cot 翻译回退链。"`；同轮真实 UI 片段的
  译文也由回退链返回，结果写入会话存储（`plugin:translator/result`）。

## 已知边界

- 回退请求经 `llm-pi-ai` 的 `ali` 路由发出；该模型只声明 `low/medium/high`，配的 `off`
  会被改选成 `low`，因此回退请求可能带有少量思考 token（不计入译文）。
- 思考翻译设置页的隐私提示仍写「发送给所选翻译服务」；回退时实际接收方是阿里云端点。
- 安装/卸载属于 profile 级改动：删除 patch 行即立即停用（热加载），链接与依赖记录可保留。
- 依赖 `translator.storage`（会话内缓存）这一私有属性；宿主若改其实现，回退会退化为
  无缓存直译，不影响可用性。插件以 `typeof storage.run === 'function'` 做能力检测。

## 文件

- `lib/index.js` — 插件主体（零依赖，纯 ESM）
- `tests/fallback.test.mjs` — 离线单测
