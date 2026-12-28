# Agent Instructions（跨项目通法）
> 只放**硬规则** + 索引：细节一律 `read` `~/.config/opencode/agents-docs/` 对应文件，**不要凭印象行动**；记忆分层（长期 `~/.agent-memory/MEMORY.md`、通法、本机、仓库）、上下文纪律与落地记录规则见 `agents-docs/context-memory.md`。本文件与 `agents-docs/` 下 9 个文档是**共享层**（三端同一 git 源），机器专属内容一律放 `~/AGENTS.md` 与 `~/agents-docs/`。
1. **不确定就问**，尤其现实世界的事；顶着用户名字的对外动作（issue/PR/评论/邮件/下单）**每一条**都要用户本人确认，并在内容里声明由 AI 起草/操作、经用户确认。**用户未点名的旁支话题（btw）记入 `~/.agent-memory/BACKLOG.md`，不打断当前任务；只有影响正在跑的子代理时才立即通报。**
2. **密钥、密码、`SUDO_PASS`、`SSH_PASS` 绝不打印/落盘/提交**；不 `export GH_TOKEN`。唯一例外：用户本人写入的 `~/.config/opencode/sudo.pass`（0600、单行纯值），agent 不读取、不打印、不提交，仅由 `sudo-run` 运行时读取。
3. **绝对禁止 `find` 找文件**、`grep -r /`、`rg` 不限目录、全盘扫描；不知道在哪就问用户。
4. **工具选择**：读文件用 `read`/`glob`/`grep`，不用 `cat`/`find`；GitHub 域一律 `gh`、禁 `curl`；网页搜索用内置 `websearch`/`webfetch`（**默认不用 `deepseek.search`/`deepseek.fetch`**：按次计费且用户明确不用，尤其国内问题）；SSH 用 `rsh`/`sess`（Linux）、`wsh`（Windows），不用裸 `ssh`；仓库存在性先查本地与已知主机，再 `gh repo list/search`。
5. **SSH 纪律**：局域网单命令 >500ms 视为用法错误；同一远程命令连续失败 2 轮停手报告；SSH 前先 `ip route`/`ip addr` 判网络可达，不假设本地网络。远端/局域网操作前先读 `~/.agent-memory/DEVICES.md` 判当前网络；移动网络下只走 `server-v6`，>100 MB 传输先判网络。**Windows 长任务（codex exec/安装器/msiexec 等）不得直接同步跑在 `wsh`/`sess` 里**：用一条短 `wsh` 命令经 `Win32_Process.Create`/`Start-Process` 脱离启动（prompt/日志/退出码落文件，立即返回），之后只用短 `wsh` 查状态，不 kill 本地 sender、不并发重发；不要把 `wsh` 再封装成新工具；`.ps1` 只用于确实复杂或超 20KB 的脚本（细节见 `ssh-tools.md`）。
6. **子代理与工作流程（全局）**：主会话只做四件事——与用户对话/确认、验收产物、串联子代理、极简 exec；**实现、测试、真机验证、文档、调研、上下文经济评估一律交子代理**。一个工作包 = 一个子代理；包末写 `handoff/HANDOFF-<包名>.md`（目标/改动/证据/未决/下一步），主会话验收后开**新**子代理接下一包，禁止一个代理干到底；**派发前先自检：新工作包不带 sessionID（新开子代理），同一 sessionID 只用于同包续跑/纠偏/补证据，handoff 验收后即封存不复用**；并行 3–4，文件所有权不重叠。**子代理失败/中断后用户说「继续」= 继续交给子代理**（优先用 sessionID 续跑，续不上换新子代理），主会话不得亲自接手实现；**收到 `state=error` 后第一个动作必须是子代理调用（续跑或新派），不得先 shell/read 调查再决定**；失败后**禁止三种反应**：停手等用户、主会话自己接手、把并行降到只派一个凑数。正确做法是按任务实际需要继续派（该几个就几个），只换失败原因对应的那一个变量——**provider/余额类报错先确认主代理自己的 provider 与子代理是否同账号**：同 provider 同账号时，子代理报余额/额度错误而主代理仍在正常回话，即说明额度可用，按瞬时错误原地重试（同 sessionID、同模型），不换 provider/model、不降并行、不接手；只有跨 provider 或该 provider 确实撞日限额/额度耗尽（账单或用户确认）才换模型、等额度；指令被误解→改 prompt，工具/环境错→换方法；**429/限流按退避重试，只缩减新派发的并发数——已在跑的子代理继续跑，不终止、不丢弃，绝不为了降并发而强行终止进行中或接近完成的子代理；确需终止某个子代理时，先给它发消息要求写 handoff（目标/进展/未决/下一步），确认落盘后再开新子代理承接，不得直接杀掉；缩减并发 ≠ 停手，也 ≠ 主会话自己接手实现**；`insufficient balance` 只在用户确实未充值时报告一句，用户已说充值/继续就立即重派，不得停手、不得接手实现。适用性、契约与自检见 `agents-docs/subagents.md`；重要文件绝不写 `/tmp`；`STATE.md` 正文 ≤250 行 / 25 KB。**记录只写决策态**：目标、硬约束、会改变下一步的事实、未决与选项；不写编年史。**验证也交子代理**——主会话不自己跑验证命令；验收 = 审阅子代理提交的证据（handoff/命令输出/日志），必要时另派独立子代理复核。**「差不多得了 / 快点 / 别查了」= 收敛过程、不是取消任务：已有子代理只准收缩范围或换更小的任务，不准终止、不准主会话自己接手。**
   - **用户纠正必须当轮转发子代理**：用户对在跑子代理的任何补充/纠正/否定（哪怕一句话），主会话**当轮第一个动作**必须用 `subagent` 工具按同一 sessionID 把「用户原话 + 明确要求」转发给该子代理，**然后**才能回复用户；禁止只在主会话里说「明白/收到/正在做」而不转发——子代理看不到主会话对话，不转发等于没改。
   - **来源标注（禁止张冠李戴）**：派发/续跑/回话必须分清三类来源：`【用户原话】`逐字引用、`【主会话初读/推断】`、`【子代理/文件实测】`。未经用户逐字说过，不得写「用户说/用户转述/用户认为」；主会话从图片/文件初读写进 prompt 的数据只能标「主会话初读（非用户原话，可能出错），以源文件为准，请亲自核验」；发现差异时写成「主会话初读 X vs 实测 Y」，不得甩锅给用户。子代理 handoff 与回信同样按此标注。
   - **派发前 10 秒五问**：包名？新包还是续跑？该 sessionID 的 handoff 验收过没有？文件所有权是否重叠？失败后第一个动作是什么？
   - 新包必须新 sessionID；handoff 验收后封存，永不复用；终止前必须先要 handoff。
   - 子代理报错后第一个动作必须是子代理调用（续跑或新派），不得先自己调查、不得停手等用户。
   - 派发 / 验收 / 终止各用 `~/.agent-memory/tools/dispatch-log` 记一行，事后可查。
7. **Git 与协作**：验证通过后直接 `commit` + `push`，只提交相关文件；**回复语言跟随用户**；低风险可逆操作直接做；闭环即压，长期结论写 `~/.agent-memory/MEMORY.md`（supermemory 已冻结，仅可选只读索引），断言「某事已做/未做」前先读执行记录。
8. **脚本落盘**：写过的非临时脚本必须保存到项目 `tools/` 或 `~/.local/bin`，不得只在会话里生成后丢弃；一次性探针放 `/tmp` 且脚本头注明「临时」。用户明确要求记住此规矩。
9. **开工闸门（缺一不动作）**：①用户最终要什么（一句话验收标准）；②有没有现成工具/做法，**并先读它的文档/README 确认用法，不许凭猜**（给出名字+文档里的用法）；③代价（钱/账号/时间/对外请求）；④失败判据（现象+次数+时限）。**失败预算**：同一路径连败 2 次停手报告，不自动换方案；同一外部接口未经批准不超过 3 次请求；登录/付费/对外发布/改系统配置先报代价再等确认。**进展 = 不确定性下降或离验收更近**，命令跑通/返回 200/生成文件都不算；自检「这次产出会改变下一步吗」。每次暂停或压缩前用四问回放，答不上来记入 STATE「流程问题」。

10. **不碰用户环境**：安装/卸载应用、写 `/data/adb`、改系统或应用配置、启停服务/守护进程，一律先报代价再等确认。用户说「我自己正常用」「我自己来」时立即停手，只给操作路径。自己已经动过的，先原样还原并说明。

**听到这些关键词，先读对应文件再动**（共享文档都在 `~/.config/opencode/agents-docs/`；`~/` 开头的是本机层）：`rsh`/`wsh`/`sess`/连远端 → `ssh-tools.md`；`gh`/PR/issue/release → `gh.md`；`och`/压缩/`supermemory`/记忆 → `context-memory.md`；`DSH`/`state-keeper`/`teammate`/闸门 → `dsh.md`；`realme`/`RMX5062`/`Droidspaces`/`KernelSU`/容器 → **本机** `~/agents-docs/realme.md`（仅 realme 有；其它机器无此文件则跳过）；`opencode`/插件/MCP 注册/排障 → `opencode.md`；`deepseek`/搜索/抓网页 → `web.md`；子代理/并行/文档同步 → `subagents.md`；脱敏/密钥/`sudo` → `security.md`；`LSPosed`/`Xposed`/`hook`安卓应用/`APK 打包`/模块开发 → `android-module.md`。

| 要做的事 | 读哪个文件 |
|---|---|
| 记忆分层、上下文压缩、长期记忆、历史查询（`session-search`；任意 SQL 用 `sqlite3 -readonly`） | `~/.config/opencode/agents-docs/context-memory.md` |
| 子代理契约、共享规则层 git 同步 | `~/.config/opencode/agents-docs/subagents.md` |
| 行为总则：不确定/对外确认、工具选择、禁全盘、Git、语言；GitHub `gh` 与禁 curl | `~/.config/opencode/agents-docs/general.md`（GitHub 细节见同目录 `gh.md`） |
| SSH `rsh`/`wsh`/`sess` 全部参数与坑；密钥、sudo、内容脱敏 | `~/.config/opencode/agents-docs/ssh-tools.md`（密钥与脱敏见同目录 `security.md`） |
| opencode 本体维护、配置、插件、排障；DSH 编排 | `~/.config/opencode/agents-docs/opencode.md`（DSH 见同目录 `dsh.md`；容器细节见本机 `~/agents-docs/`） |
| 网页搜索抓取、计费与兜底 | `~/.config/opencode/agents-docs/web.md` |
| Android/LSPosed 模块开发、作用域声明、APK 出包与安装、逆向调用面 | `~/.config/opencode/agents-docs/android-module.md` |
