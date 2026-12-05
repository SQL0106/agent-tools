# sudo-run

需要特权的命令统一入口。存在的原因：opencode 服务化（`opencode serve --service`，PPID 1）
之后，服务进程 env 里没有 `SUDO_PASS`，旧的
`echo "$SUDO_PASS" | sudo -S -p '' <cmd>` 在 agent 会话里必然拿空口令失败。

**源码**：`bin/sudo-run`（安装后 symlink 到 `~/.local/bin/sudo-run`）。

## 用法

```sh
sudo-run --help
sudo-run --check                 # 只诊断来源与一次提权测试，不执行你的命令
sudo-run <命令> [参数...]        # 执行
```

退出码：

- 命令自身的退出码原样透传（`systemctl` 的 3、`apt` 的 100 等）；
- 来源不可用且命令不在 `sudo -n` 白名单 → sudo 自己报错，rc≠0；
- 成功/失败**只看 rc**，不匹配任何提示语（因此在任何 `LC_ALL`/语言下行为一致）；
- 绝不重试：不会重复执行你的命令。

## 口令来源（只有两种，结构化）

1. 环境变量 `SUDO_PASS`（服务进程 env）；
2. 固定路径文件 `~/.config/opencode/sudo.pass`：
   - 权限必须 `0600` 或 `0400`；
   - 单行纯值，原样读取（不裁剪、不解析）；首行之后只允许空行/纯空白行；
   - 路径固定，**不接受环境变量改路径**。

另：若设置了可执行的 `$SUDO_ASKPASS`，优先走 `sudo -A`（口令留在助手文件，不进 agent 上下文）。

两种来源都不可用时退回 `sudo -n`，仅 sudoers 白名单内的命令能成功。**不猜、不交互提问。**

## 安全约束（不得放宽）

- 口令只经 **stdin** 传给 `sudo -S -p ''`：不进 argv（`ps` / `/proc/*/cmdline` 不可见）、
  不打印、不落日志、不写临时文件。
- 不把口令写进仓库、日志、命令行参数或 `opencode.json`。
- 不把 `tee` / `systemd-run` / `nft` 之类的命令往免密名单里加。
- `--check` 只输出「已设置/未设置、权限、可用性」，**不输出口令值**。

## 相关

- 远端主机若配了 sudo 子集，可用 `rsh -s <host> <单条命令>`（内部 `sudo -n`；
  复合命令一律 exit 2，改用 `rsh -f` 在脚本里自己写 `sudo -n`）。见
  [`ssh.md`](ssh.md#rsh)。
- 本机 sudoers 白名单与清单属于机器私有信息，不进本仓。