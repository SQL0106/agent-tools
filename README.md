# agent-tools

自写 agent 工具的单一仓库：远程执行、会话查询、特权调用、opencode/Claude 维护脚本。
全部是单文件 CLI（POSIX sh / bash / Python 3 标准库），没有第三方依赖。

> 原 `sshkit`（SSH 部分完整保留，细节见 [`docs/ssh.md`](docs/ssh.md)）。

## 工具一览

| 工具 | 做什么 | 细节 |
|---|---|---|
| `rsh` | Linux/Android 目标单条命令直通（base64 传输、强制 bash、agent 自愈、容器直连） | [docs/ssh.md](docs/ssh.md#rsh) |
| `rshc` | `rsh -C` 的薄包装：显式进 droidspaces 容器 | [docs/ssh.md](docs/ssh.md#droidspaces-容器直连) |
| `wsh` | Windows 目标（pwsh 7 / 5.1 / cmd 自动识别，退出码透传，默认走 sess） | [docs/ssh.md](docs/ssh.md#wsh) |
| `sess` | 每 host 一个常驻远端会话，保留 `cd`/env，单条 ~45ms | [docs/ssh.md](docs/ssh.md#sess) |
| `ssh-unlock` | 幂等解锁常驻 ssh-agent（口令只经环境变量） | [docs/ssh.md](docs/ssh.md#ssh-unlock) |
| `sudo-run` | 需要特权的命令统一入口；口令只经 stdin，rc 判定 | [docs/sudo-run.md](docs/sudo-run.md) |
| `session-search` | 只读检索本机 opencode 会话（list/search/show/tree，`--json`） | [docs/session-search.md](docs/session-search.md) |
| `och` | 旧版 opencode(v1) 会话查询脚本（新库请用 `session-search`） | — |
| `mcpctl` | 开关 Claude Code 用户级 MCP（active ↔ parked） | `mcpctl --help` |
| `oc-update` | 更新 opencode 本体与插件（识别 npm 全局 / 独立二进制两种形态） | `oc-update --help` |
| `oc-pair` | 为 opencode 服务生成本机/局域网/公网 IPv6 配对链接 | `oc-pair --help` |
| `net-verify` | 本机网络配置自检（TUN/mihomo 选择器/DNS/镜像 HTTP），`--quiet` 可接 timer | [docs/net-verify.md](docs/net-verify.md) |

`androidctl` / `apkcap` / `capdb` 是独立仓库，不在本仓。第三方工具（pnpm/uv/nmap 等）也不收。

## MCP server

`mcp/<name>/server.py` 存放 MCP server（纯 Python 3 标准库、stdio JSON-RPC）；**不进 `~/.local/bin`**，也不由 `install.sh` 安装，客户端配置里直接写 `python3 <repo>/mcp/<name>/server.py`。

| server | 工具 | 依赖 |
|---|---|---|
| `mcp/sdcard` | `sdcard_info`、`sdcard_scan`、`sdcard_put`、`sdcard_rm` | `bin/sdcard-scan`、`bin/sdcard-put`、`bin/sdcard-rm` |

注册（三端各一行，路径按本机）：opencode 在 `~/.config/opencode/opencode.json` 写 `mcp.sdcard`；Claude Code 用 `claude mcp add --scope user sdcard -- python3 <server.py>`（落在 `~/.claude.json`）；DSH 在 `~/.dsh/profiles/web/cordis.patch.yml` 写 `mcp-sdcard`。

## 安装

```sh
git clone https://github.com/SQL0106/agent-tools.git ~/agent-tools
cd ~/agent-tools
./install.sh            # bin/* 以 symlink 装到 ~/.local/bin
./install.sh --agent    # 额外装并启用 systemd user unit ssh-agent.service
```

- 安装方式是**符号链接**：`~/.local/bin/<tool> -> <repo>/bin/<tool>`。改工具就在本仓改，改完立即生效。
- 同名旧文件（普通文件或指向别处的链接）先移到 `~/.local/bin/.bak-agent-tools-<YYYYMMDD>/`，再建链接。
- `skills/session-search` 同样以 symlink 装到 `~/.config/opencode/skills/session-search`（旧的同名目录会备份到 `~/.config/opencode/skills/.bak-agent-tools-<YYYYMMDD>/`）。
- 幂等：重复跑只报告「一致」，不动任何文件。
- `rules/shared/` 是**共享规则层**（`AGENTS.md` + 9 个 `agents-docs/*.md`），用 `./install.sh --rules` 装成 `~/.config/opencode/` 下的 symlink。同步 = `git pull` + `--rules --check`；本机层（`~/AGENTS.md`、`~/agents-docs/`）永不由它触碰。

```sh
./install.sh --dry-run   # 只打印将做什么
./install.sh --check     # 只检查是否一致（一致 exit 0，有漂移 exit 1）
```

验证：

```sh
for t in rsh rshc wsh sess ssh-unlock sudo-run session-search och mcpctl oc-update oc-pair net-verify; do
    command -v "$t" && readlink "$HOME/.local/bin/$t"
done
```

装到别的 Linux 主机/容器：clone 后跑 `./install.sh`，确保 `~/.local/bin` 在 `PATH` 里。

## SSH 部分（速览）

目标选择只有三条硬规则：

| 场景 | 用什么 |
|---|---|
| Linux / Android | `rsh host '<cmd>'`；要保留状态或连续多条 → `rsh --sess host '<cmd>'` |
| Windows | `wsh host '<pwsh>'`（默认 sess；`--direct` 才一次性 ssh） |
| 进 droidspaces 容器 | 容器有 sshd → 直连它的别名；没有 → `rshc host '<cmd>'` |

- 命令本地 base64、远端解码，引号/换行/中文零转义；远端自动落 `bash --noprofile --norc`。
- 涉及 `git`/`ssh`/`scp`/`rsync` 时自动检查并自愈远端 ssh-agent；本地 agent 由 `ssh-unlock` 幂等解锁。
- sess 变慢几乎只有一种原因：keeper 陈旧 → `sess stop <host>` 重建，**不要退回裸 ssh**。
- Windows 端禁止「写 .ps1 再 `powershell -File`」（会弹窗），用 `wsh -f host -` 或 `-f host ./x.ps1`。

完整参数、容器映射、性能数字、已知限制、故障排查：**[docs/ssh.md](docs/ssh.md)**。

## 开发约定

见 [AGENTS.md](AGENTS.md)。要点：在本仓改工具（不直接改 `~/.local/bin`）、`install.sh` 装 symlink、文档与示例保持脱敏（不写真实主机名/IP/用户名/口令）。

## 许可

个人工具，WTFPL。