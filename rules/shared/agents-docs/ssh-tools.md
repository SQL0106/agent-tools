# 通法细节：SSH（rsh / wsh / sess）参数与坑

> 从 `~/.config/opencode/AGENTS.md` 拆出（2026-11-19），**原文照录、未改语义**。用到时按需 `read`，不要凭印象引用。
> 常驻硬规则与总索引见 `~/.config/opencode/AGENTS.md`。

## SSH（rsh / wsh / sess）
- **选哪个**：Linux 单条命令 → `rsh host '<cmd>'`；Windows 单条 → `wsh host '<pwsh>'`；要保留 `cd`/env 或批量 → `rsh --sess host '<cmd>'` / `wsh --sess host '<pwsh>'`；交互登录 → `rsh host`。不要用裸 `ssh host '<cmd>'`（zsh 咬 bash 语法、Windows 吞退出码）。
- **例外（可直接用 `ssh`）**：`scp` / `rsync` 传文件、`ssh -N -L/-R` 端口转发、`ssh-keygen -R` 等纯本机操作；`ssh` 只作为 `rsh`/`wsh` 的底层实现，不手写远程命令。
- **长传输/长任务放后台跑**，只看速率或结果，不反复轮询；小查询用 `rsh`（约 0.2s），不要用会阻塞的裸 `ssh`。
- Key `~/.ssh/Keys/id_ed25519`（**有 passphrase**），passphrase 在 `SSH_PASS`，**绝不 echo**。`~/.ssh/config` 的 `Host *` 已设 `IdentityAgent ~/.ssh/agent.sock` + `ControlMaster auto`（`ControlPath ~/.ssh/cm/%C`、`ControlPersist 30m`）→ 直接 `ssh`/`scp`/`git` 即可。agent 挂了：`systemctl --user enable --now ssh-agent && ~/.local/bin/ssh-unlock`。
- **铁律：远端登录 shell 可能是 zsh，模型知识默认 bash → 一律显式落 bash**。`rsh`/`sess` 已内置（`bash --noprofile --norc`）；要原生 zsh 才加 `rsh -n`。
- `rsh`（`~/.local/bin/rsh`）：`rsh -f host <file|->` 把本地脚本喂 `bash -s`（引号/换行/中文免转义）、`rsh -s host <cmd>` 走远端 `sudo -n`。命令本地 base64 后远端解码，绕开引号地狱。
- `sess`（`~/.local/bin/sess`）：每 host 一个 keeper 守护进程持 `ssh -T`，单条命令 ~45ms（Windows 从 400ms 降下来），且 `cd`/env 跨命令保留。`sess run <host>`/`--new`/`list`/`stop`/`kind [--reset]`。空闲 30 分钟回收；改过 `sess` 源码后旧 keeper 自动退役（`~/.cache/sess/<host>.sig`）；某 host 突然变慢 → `sess stop <host>`；`sess kind` 缓存中毒会表现为 rc=1 零输出 → `sess kind --reset <host>`。
- `wsh`（`~/.local/bin/wsh`）：Windows 侧默认跟随远端 `DefaultShell`（pwsh 7 / 5.1 / cmd 三种都支持，`wsh kind <host>` 查、`--shell pwsh|ps5|cmd` 切换），脚本本地 base64 后 `& ([scriptblock]::Create(...))` 执行，不嵌套子进程；输出统一强制 UTF-8。**坑**：Windows OpenSSH 下嵌套 `pwsh`/`cmd` 退出码一律被吞成 1 → 别写 `ssh win 'powershell -Command ...'`；命令长度上限 ~20KB。**禁止 `wsh host 'powershell -NoProfile'`**（2026-12-27 踩过）：这会启动交互式 PowerShell 并卡在等 stdin，直到被终止；多行脚本一律 `wsh -f host - <<'PS' … PS`，单条命令用 `wsh host '<expr>'`（由 wsh 自己交给默认 shell 执行），不要再显式起一个 shell。
- **硬规则：Windows 上禁止「写 .ps1 文件再用 `powershell.exe -File` 执行」**（用户 2026-11-05：会弹蓝窗被看到，烦人）。一律走 `wsh host -f - <<'PS' … PS`（stdin 内联）或 `wsh -f host ./x.ps1`（本地读、远端 session 0 执行、不落 Windows 文件、无窗口；`wsh` 本身就从不写 .ps1）。脚本 >20KB 才需要落文件：先 `scp` 上去，再 `wsh host '& C:\path\x.ps1'`（仍然无窗口）。只有**确实要在交互桌面里隐形执行**时才用 `Start-Process -WindowStyle Hidden` 或计划任务勾「不管用户是否登录都运行」（= session 0）。
- **`wsh --direct` 默认禁用（2026-12-12 用户硬规则）**：日常一律走 sess keeper（≈50ms/条）；`--direct` 每条重握手 0.4–30s，慢 8–600 倍。仅测试 `wsh` 本身时显式 `WSH_ALLOW_DIRECT=1`；`--direct` 与 `-f` 永远不能同用。
- **源码仓库 `~/agent-tools`**（GitHub `SQL0106/agent-tools`，public；原名 `sshkit`）：`bin/{rsh,rshc,wsh,sess,ssh-unlock,sudo-run,session-search,och,mcpctl,oc-update,oc-pair,dsh-pair}` + `systemd/ssh-agent.service` + `install.sh` + README。**在本仓改 → push → `./install.sh` 更新 symlink**；文档保持脱敏（示例用 `linux-host`/`win-host`，不写真实主机/IP/用户名）。
- **500ms 判据（2026-11-02 用户硬规则，**前提是局域网**）：局域网目标上单条 `ssh`/`rsh`/`wsh` 命令超过 500ms 即视为用法错误**，不许「等它慢慢跑」，更不许拖到 timeout/abort。走 Tailscale/广域时数值另算，但仍应先排除用法问题（先看是否走了 keeper）。正常态：`sess` keeper 约 49ms。超时几乎总是这两个原因：① 裸 `ssh` 没走 keeper；② 远端默认 shell 不匹配（典型：Windows 目标默认 shell 是 **cmd**，裸 `ssh <win-host> "powershell -EncodedCommand …"` 会被吞掉、powershell 卡在等 stdin，30s+ 才断）→ 一律 `wsh <win-host> -f <file>` / `wsh <win-host> '<code>'`。慢就先 `sess stop <host>` 重建 keeper，再不复现就说明是它。具体主机的默认 shell 与别名写在机器级 `~/agents-docs/hosts.md`，不写进共享层。
- **长任务不得同步占住 `wsh`/`sess`（2026-12-27 硬规则）**：`wsh`/`sess` 是单同步通道，长时间 `codex exec`/安装器/`msiexec` 直接跑会让后续所有命令排队或断线；典型错误是本地 `send.sh`/`sess` 卡住后 kill 本地进程，远端任务被杀/留半截状态。正确做法：一条短 `wsh host '<code>'` 用 `Win32_Process.Create` 或 `Start-Process` 脱离启动，把 prompt/log/exit 写到文件后立即返回；之后用短 `wsh` 读退出码/日志（或本地后台等待），同任务不并发重复发；发送前先用短 `wsh` 查远端是否已有同任务进程；不要把 `wsh` 再封装成新工具。简单多行用 `wsh -f host - <<'PS' … PS`；`.ps1` 仅在确实复杂（如 >20KB、需文件版脚本）时才用。
- **先判活，再动手（2026-11-02 用户：「都超过了5s，你的命令都有问题」）**：判断局域网主机通不通，只允许 `ip neigh show <ip>`（瞬时，看 `FAILED`/`REACHABLE`）+ `ping -c1 -W 0.3 -n <ip>`，全程 <0.4s。**禁止**拿 `timeout 10 wsh …` 或不带超时的 `wsh -f` 去「试一下」——主机关机/掉线时它会一路等到 keeper 超时才断（实测 61s、88s），这本身就是用法错误。判活失败就停下报告，别硬试。
- **不死磕（2026-11-02 用户原话：「wsh 一定要正常连接，一定要高效，不要死磕，重复超过多轮，立刻停下」）**：同一条远程命令连续失败 **2 轮**就必须停手——写清失败现象与已试命令，交回用户，不允许换参数/换超时/换通道反复重试。
- 主机别名与地址清单在 `~/agents-docs/hosts.md`（各机 `~/AGENTS.md` 只留索引）。
