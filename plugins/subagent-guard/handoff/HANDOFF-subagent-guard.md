# HANDOFF · subagent-guard 强化（失败后机械拦截）

日期：2026-12-07
任务源：`/tmp/opencode/subagent-guard-task.md`
目录：`/home/SQL916/.config/opencode/plugins/subagent-guard/`

## 0. 本轮独立复核结论

- 先按任务书逐条核对，再独立跑 selftest / integration / 逐场景探针，未直接采信上一轮 handoff。
- 上一轮实现总体正确，24/24 自测确实通过；但发现一个与任务书不符的缺口：
  - 任务书解除条件写的是「非 error 结果（completed / idle / **有输出**）」，
  - 原实现只认显式 `state=completed|idle|success`；若 harness 交付一个**没有 state 属性但有正文输出**的成功结果，守卫会一直锁到 15 分钟超时（旧 handoff §5 也承认此风险）。
- 已就地补上「无 state 但有输出 → 视为成功并解除」，并新增两条测试（S4c/S4d）。当前 26/26 通过。
- `package.json` 本轮未再改（上一轮已加 `npm test`）；`index.js`、`integration.js` 未改。

## 1. 目标

把「子代理 state=error 后」的约束从文字规则变成机械拦截，并把解除条件从「调用了一次 subagent」改成「这一次 subagent 成功了」；拒绝提示只给正向下一步（换 provider/model、改 prompt、按需并行多派），不给停手/请用户决定/自己接手/只派一个之类的引导。

## 2. 当前实现（逐文件）

### `guard.js`（核心状态机）

**进入锁定**
- `session.synthetic` / inbox synthetic 中 `metadata.source==="subagent"` 或正文含 `kind="subagent"`，且 state 命中 `states`（默认 `["error"]`）时 arm。
- **默认 `DEFAULT_SKIP_ARM_PATTERNS` 为空数组**：余额/鉴权失败也必须 arm，否则「换 provider 重派」的引导永远走不到；显式传 `skipArmPatterns` 仍可 opt out。
- arm 时计算 `failCount`：已有未超时 entry 则 `+1`，否则从 1 开始（超时后按新事件重新计数）。
- `reason` 由 `summarizeFailureReason()` 提取：`metadata.error/reason/message` → `data.error/reason/message` → `<background-result>` 正文 → description，压缩空白并截断 240 字符。

**保持锁定**
- `checkTool`：`subagent`/`question` 放行；**调用 subagent 本身不解除**；其余工具 block。
- 重派又失败 → 同一未超时 entry 的 `failCount + 1`，刷新 reason/时间。

**解除锁定**
- 显式成功状态：state ∈ `{completed, idle, success}` 且当前有未超时 entry → 解除。
- **本轮新增**：无显式 state、但 `<background-result>` 正文有非空输出 → 视为成功并解除（`extractBody()` 统一抽正文，失败摘要也复用）。
- 非失败、非成功的状态（`running`、默认未配置为失败的 `cancelled`）既不 arm 也不解除。
- 逃生口：用户 prompt 命中 `不用派子代理 / 你自己做 / 关掉守卫 / 解除守卫 / guard off` 解除；`subagent-guard.disabled`、`OPENCODE_SUBAGENT_GUARD=off`、`options.enabled===false` 由 `index.js` 的 `isDisabled()` 整体失效并清空已 arm 状态。
- 超时 fail-open 保留（默认 15 分钟）。

**提示语（`checkTool` block + `systemFor` 注入）**
- 结构：`第 N 次子代理失败：state=... | 失败原因摘要：... | child sessionID | 当前只允许 subagent 与 question，因此 <tool> 被拒绝`。
- 正向下一步：换 provider/model（`opencode/*-free` 日限 → `deepseek/deepseek-flash`；deepseek 余额不足 → 反向用 opencode 可用模型）、修改 prompt、按任务实际需要派多个（可并行）。
- 解除条件：`completed/idle/有输出`；仅调用不解除，再失败累计次数。
- 模型可见文本不含「停手报告用户」「请用户决定」「你自己做」「只派一个」；`你自己做` 只存在于 `exemptPatterns`（识别用户话术）。

### `selftest.js`（26 条）

- 保留 S1–S5 五场景及 S4b（idle/running 边界）。
- **本轮新增 S4c**：error → 无 state 但有输出的结果 → 解除、后续 shell 放行。
- **本轮新增 S4d**：error → 无 state 且无输出 → 保持锁定。
- 断言提示语含次数、原因摘要、`有输出`、换模型/改 prompt/并行，且不含禁用引导。
- 覆盖超时计数重置、五条豁免短语逐条生效、kill switch、跨 session 隔离、malformed 事件 fail-open。

### `package.json`

- `"type": "module"`、`"scripts": {"test": "node selftest.js"}`；本轮未改。

## 3. 证据（本轮原始输出）

### 3.1 `node selftest.js`（= `npm test`）

```
PASS parseSyntheticState extracts state
PASS summarizeFailureReason prefers explicit error field, then body
PASS S1 error result arms; shell/read/execute/edit blocked
PASS S2 subagent is allowed while armed and does not release by itself
PASS S3 a second failure keeps the lock and counts as failure 2
PASS S4 a successful subagent releases the lock
PASS S4b idle counts as success; running does not release
PASS S4c a state-less result with output counts as success and releases
PASS S4d a state-less result with no output does not release
PASS S5 normal completion never locks the session
PASS cancelled does NOT arm by default
PASS cancelled arms only when explicitly configured
PASS balance/auth failures also arm (switch provider, do not stop)
PASS non-subagent synthetic events are ignored
PASS timeout fails open and disarms; a later failure restarts the count
PASS ordinary user prompt ('继续') does NOT release the guard
PASS empty prompt also keeps the guard armed
PASS each explicit exemption phrase releases the guard
PASS exemption for another session does not release this one
PASS other sessions are never affected
PASS question is allowed by default and does not disarm
PASS custom allow list replaces the default (compress allowed, question blocked)
PASS kill switch fails open and clears state
PASS system reminder lists fail count, guidance and exemption phrases
PASS string exemptPatterns from JSON config work (including case-insensitive guard off)
PASS malformed events fail open

26/26 passed
EXIT:0
```

### 3.2 独立逐场景探针（`/tmp/opencode/subagent-guard-review-probe.mjs`，临时文件）

```
[S1] shell: block
[S1] armed: 1
[S2] subagent: allow
[S2] armed after subagent call: 1
[S3] armed: 1
[S3] failCount: 2
[S3] shell: block
[S3] message: [subagent-guard] 第 2 次子代理失败：state=error。失败原因摘要：rate limit still exceeded。child sessionID: ses_child；当前只允许 subagent 与 question（需要澄清时可问用户），因此 shell 被拒绝。正确下一步：换一个 provider/model 重派（例如 opencode/*-free 撞日限额时改用 deepseek/deepseek-flash；deepseek 余额不足或不可用时反向改用 opencode 的可用模型），或修改 prompt 后重派，或按任务实际需要派多个子代理（可以并行）。续跑同一 sessionID 或新派一个都可以。解除条件：只有一次 subagent 返回非 error 的成功结果（completed/idle/有输出）才解除锁定；仅仅再次调用 subagent 不会解除，再次失败会累计失败次数。普通用户消息（包括「继续」）不会解除拦截；只有用户显式发送「不用派子代理」「关掉守卫」「解除守卫」或「guard off」才解除。临时关闭也可创建文件 ~/.config/opencode/subagent-guard.disabled。
[S4] armed after completed: 0
[S4] shell after release: allow
[S5] armed: 0
[S5] shell: allow
[S4c] state-less output accepted: true
[S4c] armed: 0
[MSG] contains 停手报告用户: false
[MSG] contains 请用户决定: false
[MSG] contains 你自己做: false
[MSG] contains 只派一个: false
[MSG] has deepseek/deepseek-flash: true
[MSG] has opencode/*-free: true
[MSG] has 修改 prompt: true
[MSG] has 并行: true
[ESC] 不用派子代理 -> armed: 0
[ESC] 你自己做 -> armed: 0
[ESC] 关掉守卫 -> armed: 0
[ESC] 解除守卫 -> armed: 0
[ESC] guard off -> armed: 0
[ESC] 继续 -> armed: 1
[ESC] disabled -> shell: allow

REVIEW PROBE OK
EXIT:0
```

五场景汇总：

| 场景 | 结果 |
|---|---|
| S1 error → shell | `block`，提示含「第 1 次」+原因 |
| S2 error → subagent | `allow`，调用后仍 armed=1 |
| S3 error → subagent → error | 仍 armed，failCount=2，提示「第 2 次」+新原因 |
| S4 error → completed | armed=0，后续 shell `allow` |
| S5 正常 completed | 从未 armed，shell `allow` |

### 3.3 `node integration.js`（语法 + 冻结策略集成）

```
arm(error): armed=1 accepted=true
question while armed: allow
prompt '继续': armed=1
shell after '继续': block
prompt exemption: armed=0
shell after exemption: allow

log events:
  arm {"sessionID":"ses_integration","state":"error","childID":"ses_child","failCount":1,"reason":"Test Token Plan request rate limit exceeded"}
  prompt-keep-armed {"sessionID":"ses_integration","textLength":2,"reason":"ordinary user prompt does not release the guard"}
  disarm {"sessionID":"ses_integration","reason":"explicit user exemption: /不用派子代理/","state":"error","childID":"ses_child","failCount":1}

INTEGRATION OK
EXIT:0
```

### 3.4 语法检查

```
node --check index.js      -> 0
node --check guard.js      -> 0
node --check selftest.js   -> 0
node --check integration.js-> 0
```

## 4. 状态机一览

| 事件 | 锁定前 | 锁定中 |
|---|---|---|
| subagent 失败（state=error） | 进入，failCount=1，记录原因摘要 | 保持，failCount+1，刷新原因/时间 |
| subagent 成功（completed/idle/success） | 不进入 | **解除** |
| 无 state 但有非空输出 | 不进入 | **解除**（本轮新增） |
| subagent 运行中/未配置的 cancelled | 不进入 | 保持（不解除） |
| 其它工具（shell/read/execute/edit/write…） | 放行 | 拒绝 |
| subagent / question | 放行 | 放行（不解除） |
| 用户普通消息（含「继续」） | 放行 | 保持 |
| 用户显式豁免短语 | 放行 | 解除 |
| `subagent-guard.disabled` / env off / enabled:false | 放行 | 放行并清空 |
| 超时 15 分钟 | — | fail-open 解除；下次失败从 1 计 |

## 5. 未决 / 风险

1. **插件实例与计数**：本机 v2.4.4 的真实日志显示同一失败事件会被多个插件实例各记一次 `arm`（同一时刻 3 条、各自 `failCount=1`），说明每个 session 各有一个插件实例、各自持有内存状态；父会话自己的实例能收到并 arm，拦截有效。但如果未来 harness 向**同一实例**同时投递 `session.synthetic` 与 inbox synthetic，`failCount` 可能一次事件 +2。当前日志未见同实例重复投递，故未加去重，避免掩盖真实重派失败。
2. `cancelled` 默认不算失败；若实际观察到「取消 = 变相失败」，可配 `options.states: ["error","cancelled"]`（已有测试覆盖）。
3. 失败原因摘要取正文前 240 字符，超长堆栈会截断（可接受）。
4. 状态在内存中：重启 opencode 会清空锁定（同时也意味着改代码必须重启才生效）。
5. 本轮验证仍是纯逻辑假事件 + 真实日志观察，未在真实 opencode 进程内做端到端触发；重启后可用 `debug: true` 观察 `arm/disarm` 事件。

## 6. 生效所需操作（未执行）

插件在 opencode 进程启动时加载，`guard.js` 改动需重启进程才生效：

- 前台 TUI：在 opencode 内 `/exit`（或 Ctrl+C）退出，再重新运行 `opencode`。
- 若以 `opencode serve` / 后台服务方式运行：重启对应进程、重新连接 TUI。
- 重启后可 `tail -f ~/.local/share/opencode/log/subagent-guard.log` 看 `loaded` 行，并确认 `arm`/`disarm` 事件。

> 本次未重启、未杀任何进程。

## 7. 边界自查

- 只改了 `plugins/subagent-guard/` 下 `guard.js`、`selftest.js`，以及本 handoff；`package.json` 沿用上一轮改动（含 `npm test`）。
- 未改 `~/.config/opencode/AGENTS.md`，未改其他插件，未重启/杀进程，未打印密钥。
- 临时探针位于 `/tmp/opencode/`，非项目文件。
