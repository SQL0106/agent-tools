# 通法细节：DSH（DeepSeek Harness）专用 —— opencode 请忽略

> 从 `~/.config/opencode/AGENTS.md` 拆出（2026-11-19），**原文照录、未改语义**。用到时按需 `read`，不要凭印象引用。
> 常驻硬规则与总索引见 `~/.config/opencode/AGENTS.md`。

## DSH（DeepSeek Harness）专用 —— opencode 请忽略本节

本节描述的是**另一个 agent**（DSH）的配置，opencode 不需要、也不应该照做。

- **指令共享**：DSH 的 `dsh-agent-instructions` **不解析 `@import`**，入口必须是普通文件，所以 `~/.dsh/AGENTS.md` 不是软链，由 `dsh-agents-gen`（`~/agent-tools/bin/`）生成，内容 = 共享 `~/.config/opencode/AGENTS.md` + 本机 `~/AGENTS.md` + DSH 专属 `~/.dsh/AGENTS.dsh.md`（三段以 HTML 注释分隔，**不要手改入口**）；改共享或本机层后重跑生成器，`--check` 校验（rc=0 一致）。
- **记忆**：DSH 用官方插件 `dsh-supermemory`，工具是 `memory_search` / `memory_save` / `memory_forget`，每轮 `agent/pre-step` 自动召回；容器 tag 已设为 `opencode`，与 opencode 共用同一批记忆。
- **MCP 动态挂载**：`mcpctl`（`~/.local/bin/mcpctl`）看状态、`mcpctl on|off <名>` 切换、`on-all`/`off-all` 批量；改完自动 touch `~/.dsh/profiles/web/cordis.patch.yml` 热重载。只常驻 `mihomo` 和 `deepseek`，其余（`fetch`/`filesystem`/`chrome-devtools`/`playwright`/`dexsql`/`psy-dev`）用时再挂——每挂一个都要为它的工具定义付 token。
- **压缩**：没有 `compress` 工具，靠 `dsh-compaction-basic` 自动阈值（1M 窗口的 80%）+ `/compact` 手动压。
- **更新**（`~/.local/bin/dsh-update`，已并进 `upgrade` 别名；2026-11-09 实测通过；无此文件的机器以 `command -v`/`upgrade` 实测）：自动识别安装前缀（`~/.local/node24` 形式的 node24 安装、或标准 `~/.local`）→ 查 npmjs/npmmirror 的 dist-tag 取最高版本 → 先停 `dsh-web`、清 `@deepseek-ai/.dsh-*` 残留临时目录（否则 npm 报 `ENOTEMPTY: rename dsh -> .dsh-xxx`；清理失败会告警）→ `npm install -g --prefix <前缀> @deepseek-ai/dsh@<ver>` → 各 profile `dsh plugin update`（2026-11-10 起 ACP 桥已拆，不再有 `dsh-subagent-acp` 版本对齐段） → `--dump-config` 验证 → 拉回 `dsh-web`。参数：`hold` 把当前 active `dsh --version` 记入 `~/.dsh/update-hold`，held 期间跳过 registry 查询与包升级、仍跑插件更新/profile 验证/重启，`--force` 不绕过 hold，active 版本与记录不一致时告警并把 hold 改成当前版本；`unhold` 删除 hold 文件并恢复升级（幂等）；`--check` 只看不装、不 stop/restart、不写状态（hold 不一致只告警不改文件）；`--force` 同版本重装；`--restart`、`--skip-plugins`、`--tag <t>`。退出码：0 成功（含已最新、held、hold/unhold、help），1 更新失败（registry/npm/版本校验/插件更新/profile 验证/重启等），2 参数错误。注意 dsh 的 engines 要求 node ≥24.9（老 node 22 只有 EBADENGINE 警告，实测可用；版本以 `dsh --version` 为准）。
- **bash 工具没有登录环境**（2026-11-05）：DSH 由 systemd 拉起，进程 env 几乎是空的；bash 工具跑 `bash -c`、**不读 `.bashrc`/`.zshrc`**，所以 `SUDO_PASS`/`SSH_PASS`/`SSH_AUTH_SOCK` 默认都不存在，别名和函数也没有。
  对策：需要 sudo/ssh 时先 `. ~/.config/dsh/env.sh`（只从 zshrc 白名单取 7 个变量，chmod 600，不复制密钥）；已给 `~/.agent-oc/dsh-web-run.sh` 加了自启加载，重启 `systemctl --user restart dsh-web` 后自动生效。
  推论：任何"凭 rc 里定义过"的假设都要先验证（`command -v` / `[ -n "$VAR" ]`），不要直接写进命令里。

### DSH 编排栈（2026-11-09 点火；opencode 忽略）

> **接手提示**：本机 DSH 编排栈项目的交接记录在 `~/.agent-oc/dsh-harness/STATE.md`，**接手先读它**（状态、待决、下一步命令、教训都在里面）。


用户定的目标形态：**一个 Lead 对接人 → 若干 teammate 各管一摊（统一调度、共享任务板）→ 各自再派 subagent 干小活**，用最小上下文做最多事；跨会话共享经验；交付前过三道对抗闸门。

- **agent-team**：profile bundle `@deepseek-ai/dsh-experimental-agent-team-profile`（默认 off，已启用）。9 个工具：`spawn_teammate` / `send_message` / 等待 / 中断 / 共享任务板，Lead 才能建队友，上限 8。启用后旧的 `subagent`/`subagent_fork` 名义上被团队工具取代，但 **agent preset `preset-standard` 的 delegation 组仍给每个 agent 注册 spawn/fork 委派工具**（Lead 与 teammate 都有；团队工具对全 agent 暴露、调用时才按角色拒绝）。**2026-11-10 用户拍板拆除 opencode ACP 桥**（web/headless/webcanary 的 `subagent-acp` 注册与 `dsh-subagent-acp` 依赖均已移除）；opencode 本体仍可独立使用，但 DSH 不再内部桥接。**sk profile 与当前 dsh 版本不兼容、冷启动即被 disable；sk 只当插件单测/压缩重放冒烟环境，不能代表团队能力（版本以实测为准）。**
- **压缩即重放**：本机插件 `dsh-state-keeper`（`~/.dsh/plugins/`）。压缩真正发生（`compaction/summary`）后，把 `$cwd/STATE.md`、`.agent/STATE.md`、`PROGRESS.md` 的**内容**直接注入上下文（全局 `~/.dsh/STATE.md` 由共享经验单独注入，不重复算现场）；不再依赖「记得去读」。所以**每个项目都该有 STATE.md**，否则压缩后无现场可重放。**状态（2026-11-10 00:0x 起）：已 live 并复核**（`plugin_manager` 里 `include:state-keeper` active、会话工具表有 `publish_finding`、每会话首步收到 `source.kind=state-keeper-shared` 注入）。注意：**插件源码改动会在 profile 内容变化触发 reconcile 时一起重载，但不保证**——改完必须实跑行为级复验，不要只看配置。
- **共享经验**：`publish_finding` 工具往 `~/.dsh/STATE.md` 追加已确认结论（时间戳为本地时间 + 显式 `+08:00` 偏移）；新会话（**本进程内**，含 spawn/fork 子代理；ACP 子代理在别的进程，拿不到）启动时注入，压缩后重放 → 打破会话隔离。发现全局根因就写一条。真实 A→B 闭环证据：`~/.agent-oc/dsh-harness/gate/f4/EVIDENCE.md`。**live 已验证**（2026-11-10 多会话收到 `state-keeper-shared`）。注意：`publish_finding` 只写 `~/.dsh/STATE.md`，**opencode 看不到**；跨工具共享经验要走 supermemory（`memory_save`），或后续给 `publish_finding` 加双写。
- **开新会话**：`open_session` 工具（插件 `dsh-session-opener`，仅 Web profile 有效）→ `task`/`cwd`/`title`。cwd 可指向全局目录，用于「单开一个 agent 去修全局问题」。**live 已验证**（2026-11-10：开新会话并自动归入对应 workspace）。注意：未注册目录会被登记成新 Workspace（同路径幂等），**存量会话不追溯**；workspace 归属要求 cwd 与 `workspace.path` 严格相等，子目录不能并入父 workspace。
- **交付闸门**：skill `delivery-gate`——审查 → 基础跑通 → 目标验证，三道串行、各用全新 agent、**隔离的是结论，不是线索**：三道共享问答板（`gate/questions.md` / `gate/answers.md`），有 open 问题牵涉自己范围时只能 `FAIL(pending)`；全过才交付。
- 以上插件源码在 `~/.dsh/plugins/`（`dsh-state-keeper`、`dsh-session-opener`），测试 `node --test ~/.dsh/plugins/dsh-state-keeper/test/*.test.mjs ~/.dsh/plugins/dsh-session-opener/test/*.test.mjs`（2026-11-10 00:5x：27/27 通过；运行态另核 `dsh --profile web --dump-config` rc=0 与 `plugin_manager` 里 `include:state-keeper`/`include:session-opener`/`dsh-file-claim` 的 `fiberPhase=active`）；落地记录 `~/.agent-oc/dsh-harness/STATE.md`，prior-art 评估 `~/.agent-oc/dsh-harness/prior-art.md`。
- 坑：改 profile 的 `package.json`/`cordis.patch.yml` 会触发 `dsh-hmr` 重载插件（先 stop 再 start），**别在长任务中途改**；**新增 bundle / 插件源码改动可能随 reconcile 热重载、也可能不**（2026-11-10 `dsh-file-claim`、`dsh-state-keeper` 实测热载；2026-11-09 F1 曾不热挂）——一律回读运行态（`plugin_manager` include 列表、新会话工具表、实际行为），只看 `--dump-config` 会误判。验证组合而不重启的办法是复制 profile 做 canary，再 `dsh --profile <canary> --dump-config`。
- **多会话写保护**：`dsh-file-claim`（web profile，已 live）。编辑前 `claim_files` 认领、写完 `release_files`；`who_claims`/`claim_status` 查占用；被他人占用时可用 `pending_write`/`pending_apply` 三路合并。写守卫是 **fail-open/advisory**（bash/IDE/git 可绕过），会在文件旁写 `*.dshclaim` 边车、工作区根留 `.dsh-file-claim.audit.jsonl` 审计。
