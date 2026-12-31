# 通法细节：opencode 本体维护（配置 / 插件 / 排障）

> 从 `~/.config/opencode/AGENTS.md` 拆出（2026-11-19），**原文照录、未改语义**。用到时按需 `read`，不要凭印象引用。
> 常驻硬规则与总索引见 `~/.config/opencode/AGENTS.md`。

## opencode 本体维护（通则）
- V2 是 **client-server**：TUI 连后台服务，服务持有会话/配置/插件/工具执行。**配置改动不需要重启**（自动 watch + `/reload`）；只有服务卡死才 `opencode service restart`（**绝不在会话内 restart**，会自杀）。
- 全局配置 `~/.config/opencode/opencode.json(c)`；项目配置任意目录的 `opencode.json(c)` 或 `.opencode/opencode.json(c)`（从根向下合并，`.opencode` 覆盖直接配置）。TUI 设置（主题/键位/输入）在 `~/.config/opencode/cli.json`，**不是** `opencode.json`。
- 排障入口：`opencode service status`、`opencode api get /api/info`、`~/.local/share/opencode/log/opencode.log`（`grep -a`，按 `role=cli` / `role=server` 分）。
- 当前插件（`plugins` 字段）：`@kkchengg/opencode-redact@latest`、`opencode-supermemory`、`@tarquinen/opencode-dcp@latest`、本地 `subagent-guard`（`~/.config/opencode/plugins/subagent-guard/`）。
- `opencode upgrade` 在本机代理下会超时 → 用 `oc-update` 别名（脚本 `~/.local/bin/oc-update`；本机安装形态与细节见 `~/agents-docs/opencode-local.md`，该机若无 `agents-docs/` 则以 `command -v opencode` / `opencode --version` 实测）。
- 每个项目的会话历史跟 `project` 绑定：**在哪个目录 `opencode`，会话就落哪个项目**；跨项目用 `Ctrl+O`（同时列 recent sessions 与 projects）。`opencode session list` 只列当前项目；`opencode stats --project <id|.>`。搬迁会话用 `session_move` 工具（会同时改 `directory` 与 project 绑定），不要用 export/import（会换新 ID）。

## subagent-guard（2026-12-05 包 J 落地；同日修正 prompt/states 缺陷）

把「子代理 `state=error` 后主会话不得先 shell/read」从文字规则变成机械拦截。

- **位置**：`~/.config/opencode/plugins/subagent-guard/`；`index.js` 挂 hook，`guard.js` 纯逻辑无副作用，`selftest.js` 假事件单测（`node selftest.js`），`integration.js` 假事件集成探针。
- **加载**：`opencode.json` 的 `plugins` 用对象形式 `{ "package": "<绝对路径>", "options": {...} }`；可选 `enabled`、`debug`、`states`、`allow`、`exemptPatterns`、`timeoutMs`。
- **默认值**：`states` 只有 `["error"]`；`allow` 为 `["subagent","question"]`；15 分钟超时。**`cancelled` 被硬性忽略**（即使配置写了 `["error","cancelled"]` 也不 arm，并在收到 cancelled 时解除已有拦截，用户取消不阻碍主代理干活）。
- **触发**：订阅 `session.synthetic` 与 `session.inbox.enqueued/delivered`；只认 `metadata.source="subagent"` 且 `state` 在 `states` 内的 `<background-result kind="subagent" ...>`（`cancelled` 除外）。
- **动作**：`ctx.tool.hook("execute.before")` 对同 session 的非 `allow` 工具**抛错阻止**（错误消息直接进模型上下文）；`ctx.session.hook("context")` 同时注入 `<subagent-guard>` 系统提示。
- **解除**：①**成功的子代理结果**（`completed`/`idle`/有输出；仅仅再次调用 `subagent` 不解除）；②`cancelled`（用户取消，解除已有拦截，且永不 arm）；③超时；④kill switch；⑤**用户显式豁免短语**：`不用派子代理` / `你自己做` / `关掉守卫` / `解除守卫` / `guard off`（`options.exemptPatterns` 可改）。**普通用户消息（包括「继续」）不解除**——这正是要防的场景；合成消息不触发 `prompt` hook，也不会自解除。
- **开关**：`opencode.json` 里 `options.enabled=false`（保存即 reload）；或 `touch ~/.config/opencode/subagent-guard.disabled`；或服务进程环境变量 `OPENCODE_SUBAGENT_GUARD=off`。
- **日志**：`~/.local/share/opencode/log/subagent-guard.log`；`arm`/`prompt-keep-armed`/`block`/`disarm` 必记，`debug:true` 额外记每次 `execute.before`。
- **限界**：只拦**模型工具调用**，TUI 直连的 shell 与人为操作不走此 hook；插件在失败消息之后才加载的旧事件不补 arm；`insufficient balance`/`余额不足`/`invalid api key`/`unauthorized` **同样 arm**（余额/auth 不豁免，与 `AGENTS.md` 第 6 条一致：同账号且主代理仍能回话＝瞬时错误，重派/续跑子代理；只有跨 provider 或用户确认额度耗尽才停手报用户）。armed 期间模型只能用 text/`question`/`subagent`；要亲自做需发豁免短语或 kill switch。
- **证据**：V2 `tool.hook("execute.before")` 内 `throw` 即拒绝工具调用，官方迁移文档的 guard 示例：<https://opencode.ai/docs/build/plugins/migrate-v1>；事件字段见 <https://opencode.ai/docs/openapi.json> 的 `session.synthetic` / `session.inbox.enqueued`。
