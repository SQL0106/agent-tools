# AGENTS.md — agent-tools 仓库约定

> 本仓是自写 agent 工具的唯一源。上层规则见 `~/.config/opencode/AGENTS.md`，
> SSH 用法细节见 [`docs/ssh.md`](docs/ssh.md)，SSH 实现坑与维护笔记见
> [`docs/ssh-internals.md`](docs/ssh-internals.md)。

## 目录

```
bin/          全部可执行入口（单文件，无第三方依赖）
skills/       opencode/Claude 技能源（session-search）
systemd/      user unit
docs/         工具细节与已知坑
tests/        冒烟测试
install.sh    symlink 安装 + 可选 ssh-agent unit
```

## 硬约定

1. **改工具在本仓改，不要直接改 `~/.local/bin`。** 安装方式是 symlink：
   `~/.local/bin/<tool> -> <repo>/bin/<tool>`。在 `~/.local/bin` 里改会被下一次
   `./install.sh` 覆盖，而且丢了版本历史。
2. **新增工具**：放 `bin/`，保持单文件、只依赖 POSIX sh / bash / Python 3 标准库；
   可执行权限 755，首行写明确 shebang。需要共享代码时再建 `lib/` 并在入口里用
   相对仓库路径加载，不要依赖 `~/.local/lib` 之类仓库外路径。
3. **安装/卸载只走 `install.sh`**：同名旧文件会备份到
   `~/.local/bin/.bak-agent-tools-<YYYYMMDD>/`，该目录与 `*.bak-*`、`.agent/`
   都不进仓库。`--dry-run` 先看，`--check` 验一致性。
4. **脱敏是硬要求**：文档、注释、示例里不写真实主机名、IP、用户名、密钥路径内容、
   口令。示例统一用 `linux-host` / `android-host` / `ctr-host` / `win-host`。
   代码里的本机路径一律 `$HOME` / `os.path.expanduser("~")`，不写死 `/home/<user>`。
5. **口令不落盘、不打印、不进 argv**：`sudo-run` 与 `ssh-unlock` 的既有约束不得放宽
   （详见 `docs/sudo-run.md`、`docs/ssh.md#ssh-unlock`）。
6. **只读优先**：查询类工具（`session-search`、`och`）对 opencode DB 一律
   `mode=ro`，不加写操作。
7. **提交前**：`bash -n` / `sh -n` / `python3 -m py_compile` 全过，再跑
   `tests/smoke.sh`；`git status` 里不应出现 `.bak-*`、`__pycache__`、`.agent/`。

## 工具归属

| 目录/文件 | 说明 |
|---|---|
| `bin/rsh` `bin/rshc` `bin/wsh` `bin/sess` `bin/ssh-unlock` | SSH/远程执行，细节与坑见 docs/ssh.md、docs/ssh-internals.md |
| `bin/sudo-run` | 特权命令入口，见 docs/sudo-run.md |
| `bin/session-search` + `skills/session-search` | opencode 会话只读检索，见 docs/session-search.md |
| `bin/och` | 旧版 v1 库查询，新库用 session-search |
| `bin/mcpctl` | Claude Code MCP 开关 |
| `bin/oc-update` `bin/oc-pair` | opencode 本体更新 / 服务配对 |
| `bin/net-verify` | 本机网络自检（TUN/mihomo/DNS/镜像），见 docs/net-verify.md；`--timers` 装 timer |
| `rules/shared/` | 共享规则层（三端同一 git 源）；`./install.sh --rules` 装 symlink，`--rules --check` 校验 |

`androidctl`、`apkcap`、`capdb` 保持独立仓库，不并入本仓；第三方工具也不收。

## 最容易踩的 SSH 坑（改协议/改实现前必读）

- **sess 变慢 = keeper 陈旧**（每条几十秒）：`sess stop <host>` 重建，不要退回裸 ssh。
- **`exit` 会杀掉常驻 shell**（rc=255），下次自动重建；这是预期行为。
- **Windows 嵌套 `powershell`/`cmd` 的退出码会被吞成 1**：不要手写
  `ssh win 'powershell ...'`，只写 `wsh`。
- **远端 agent 死而 socket 还在** → `Permission denied (publickey)`；`rsh` 在命令涉及
  `git`/`ssh`/`scp`/`rsync` 时自动修，关掉时手工
  `rm -f ~/.ssh/agent.sock && systemctl --user restart ssh-agent && ssh-unlock`。
- **容器映射只在进容器时生效**：裸 `rsh host` 永远落宿主 shell；优先给容器 sshd 配独立别名。
- **`rsh -s` 只接受单条命令**（复合命令 exit 2）：改用 `rsh -f`。

完整清单（协议帧、缓存中毒、容器探测、droidspaces 细节）见
[docs/ssh-internals.md](docs/ssh-internals.md)。