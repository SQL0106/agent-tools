# 通法细节：sudo / 内容脱敏（opencode-redact）/ 密钥

> 从 `~/.config/opencode/AGENTS.md` 拆出（2026-11-19），**原文照录、未改语义**。用到时按需 `read`，不要凭印象引用。
> **2026-12-05 修订**：sudo 段已重写（服务化后 `SUDO_PASS` 失效，改用 `sudo-run`）；`AGENTS.md` 中已找不到那条旧 idiom，sudo 细节以本文件为准。
> **2026-12-05 二次修订**：口令来源定为「双来源」（免密白名单 + 用户可选的 0600 文件），与 `AGENTS.md` 第 2 条的例外一致。
> 常驻硬规则与总索引见 `~/.config/opencode/AGENTS.md`。

## sudo / 特权命令
- **本机没有全免密**，只有命令级白名单（sudoers 文件与清单见 `~/agents-docs/hosts.md` §三），按类别：包管理（`apt` 系/`dpkg` 系/`install`）、服务与电源（`systemctl`/`service`/`reboot`/`shutdown`）、Node 工具（`npm`/`npx`）、pentest 若干；其余仍要密码。
- **服务化后 `SUDO_PASS` 环境变量不再继承（2026-12-05 实测）**：`opencode serve --service`（PPID 1）的进程 env 只有 `SURFING_*` 等；它历史上只存在于手工 `export` 过的交互 shell，`.bashrc`/`.profile`/`agent.env`/keyring 里都没有导出记录。所以旧 idiom `echo "$SUDO_PASS" | sudo -S -p '' <cmd>` 在新会话里等于拿空口令，必然失败。持久来源见下面的「双来源」。
- **统一入口 `sudo-run`**（`~/.local/bin/sudo-run`，已在服务进程 PATH 内）：
  - `sudo-run <cmd...>`：来源可用则 `sudo -S -p ''` 执行（口令走 stdin）；来源不可用则退回 `sudo -n`（仅白名单命令可用）。**成功/失败只看退出码，不匹配任何提示语/错误文案**，因此在任何 `LC_ALL`/语言下行为一致；命令自身的退出码（如 `systemctl` 的 3、`apt` 的 100）原样透传，且绝不重试（不会重复执行）。各分支均用 `exec`，包装进程 PID 即 sudo/命令 PID，退出码与信号直接归属 sudo/命令。
  - 来源优先级：① 可执行的**普通文件** `$SUDO_ASKPASS`（`-f` 且 `-x`，目录不算；走 `sudo -A`，口令留在助手文件，不进 agent 上下文）；② 环境变量 `SUDO_PASS`；③ `~/.config/opencode/sudo.pass`。**口令载体只有这些结构化形式，文件路径固定、不接受 env 改路径**。文件须为**普通文件且非 symlink**（FIFO/目录/symlink 不打开直接拒绝），0600 或 0400、首行非空且 ≤512 字符、原样读取（不裁剪不解析），首行后只允许空行/纯空白行；格式或权限不合规一律按「无来源」处理，不猜、不解析。调用 sudo 前会先取出所需值并 **`unset SUDO_PASS`**，sudo 环境里不会带口令环境变量。
  - 口令只经 stdin 传给 `sudo -S -p ''`，**不进 argv**（`ps`/`/proc/*/cmdline` 看不到）、不打印、不落日志、不写临时文件。**stdin 注意**：有口令来源时 stdin 被 `sudo -S` 用于读口令，命令本身拿到的是空 stdin；需要向命令喂 stdin 时用可执行 `SUDO_ASKPASS` 助手（`-A` 分支保留调用者 stdin），或在命令内部读文件。
  - 诊断：`sudo-run --check`（结构化列出 `SUDO_PASS`/`SUDO_ASKPASS`/口令文件状态 + 合规性 + 一次 `id` 提权测试，全看 rc；**不接受命令**，带多余参数打印用法并 exit 2；**绝不打印口令值**）。
- **口令来源：双来源（2026-12-05 用户拍板）**：
  1. **免密白名单**（sudoers，类别见上）：`sudo -n` 直接可用，不需要任何口令；
  2. **可选文件** `~/.config/opencode/sudo.pass`：由用户本人写入，普通文件（非 symlink）、0600 或 0400、单行纯值（首行非空 ≤512 字符）；文件可以不存在——不存在时 `sudo-run --check` 会如实报告「未设置」，白名单外命令仍按无来源失败。
- **文件的性质与边界**：同一 uid 的进程都能读它，**只能靠规则约束 agent 不去读**；agent 不写入、不读取、不打印、不提交。`sudo-run` 是唯一读取方，运行时按次读取，**改完即生效、不需要重启 opencode**。`AGENTS.md` 第 2 条「绝不打印/落盘/提交」的唯一例外就是它（该条与本条互引）。
- 仍然禁止：把 `tee`/`systemd-run`/`nft` 之类往免密名单里加；把口令写进仓库、日志、命令行参数或 `opencode.json`。
- 远端主机若配了子集，可用 `rsh -s <host> <cmd>`（内部 `sudo -n`）。

## 内容脱敏（opencode-redact，v2 插件）
- 插件 `@kkchengg/opencode-redact`（v2 插件 API，支持 `prompt` / `context` / `tool.execute.before` 钩子；版本以插件管理实测），替代 v1 的 `opencode-vibeguard`（v2 插件 API 变了，v1 插件加载不了）。
- **内置规则、无配置文件**：aws/gcp/github/gitlab/openai/anthropic/slack/stripe/npm/pypi token、jwt、private-key、`credential`（形如 `password: …`、`api_key=…`、`secret=…`、`token: …`）。占位符 `[REDACTED:<rule>:<指纹>]`：发送前替换、工具执行前还原。
- **不脱敏**：IPv4、邮箱、手机号、身份证、UUID、MAC；**也不支持自定义关键词** → sudo/WiFi 密码等只能靠铁律（不打印、不落盘）。
- 失效场景：服务重启后旧历史里的占位符无法还原；base64/分段/非 `key = value` 形式的密码不匹配。
- 孤儿文件（可删）：`~/vibeguard.config.json`、`~/.config/opencode/vibeguard.off.json`。

## 密钥管理（指路，原文分散）

- GitHub token / `GH_TOKEN` 禁令：见 `~/.config/opencode/agents-docs/gh.md`（`gh` 已登录的 OAuth token、`--insecure-storage`、撤销链接、`绝不打印/落盘/提交`）。
- SSH key / `SSH_PASS` / ssh-agent：见 `~/.config/opencode/agents-docs/ssh-tools.md` 与 `~/agents-docs/hosts.md`。
- supermemory apiKey / DeepSeek key：见 `~/.config/opencode/agents-docs/context-memory.md` 与 `web.md`。
