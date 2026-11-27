# dsh-hide-context-rows

隐藏「对话」流里的 `上下文注入 · <producer>` 行（DSH 每次请求注入的 runtime context：
`time-context`、`ptc-mode` 等）。这些是持久化的 context 消息在 chat 里的投影，
0.2.2-rc.3 起会画成 DisclosureRow，核心没有开关。

- 只影响「对话」标签的渲染；「轨迹」页、会话事件、发给模型的输入都不变。
- 卸载插件即恢复；运行时可在控制台执行 `__dshHideContextRows.off()` / `.on()`。
- 判据：行内承载 producer 的 `span[data-context-source]`，与界面语言无关。

## 诊断日志

宿主半每次激活写一行面包屑，位置是 **`~/.dsh/logs/hide-context-rows.log`**
（遵循 `DSH_HOME`，若设置则写 `$DSH_HOME/logs/`）。它只用来区分「插件没加载」和
「加载了但客户端半没生效」，不记录任何会话内容。

**这个文件不再写进插件目录**，包目录保持干净检出。

## 安装

放在 profile 的 node_modules 下并在 profile 的 `cordis.patch.yml` 加一项：

```yaml
- insert:
    - id: hide-context-rows
      name: dsh-hide-context-rows
      config: {}
```

注意：不能写成顶层 `- id: … name: …`。那是「覆盖已有条目」的语法；目标 id 不存在时
Loader 会 warn 后跳过，插件不会加载（2026-11-14 踩过）。

然后重启 DSH（或刷新页面让客户端 bundle 重新加载）。
