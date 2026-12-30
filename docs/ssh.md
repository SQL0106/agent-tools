# SSH tool details (rsh / wsh / sess / ssh-unlock)

> This page details the SSH part of `agent-tools`; see [`../README.md`](../README.md) for the overview and installation,
> and [`ssh-internals.md`](ssh-internals.md) for maintainer conventions and implementation pitfalls.

Remote execution has two recurring pain points: **quote parsing** and **process startup cost**. `ssh host '<cmd>'` goes through two layers of shell (one local, one remote), so every added quote means guessing how the remote side parses it; Windows is worse — when the default shell is PowerShell, every command burns a fixed ~400 ms on process startup, and nested `pwsh`/`cmd` exit codes get swallowed too.

This toolset solves both problems at once:

- **`rsh`** — Linux/POSIX targets: the command is base64-encoded locally, decoded and executed remotely, with zero escaping for quotes/newlines/CJK; it forces bash (even if the remote login shell is zsh).
- **`wsh`** — Windows targets: the script is base64-encoded and handed to the **remote default interpreter** (pwsh / 5.1 / cmd, switchable with `--shell`), with exit codes propagated faithfully.
- **`sess`** — a persistent remote session: `cd`, environment variables and functions survive across commands, at a fixed ~45 ms per command (Windows drops from 400 ms to 47 ms).
- **`ssh-unlock`** — idempotently unlocks the persistent ssh-agent; the passphrase passes through an environment variable only once and is never written to disk.

Zero third-party dependencies: three POSIX sh scripts + one Python 3 standard-library script.

```
bin/rsh           POSIX target shell (bash semantics + base64 transport)
bin/wsh           Windows target shell (three interpreters: pwsh / 5.1 / cmd + base64 transport)
bin/sess          persistent session daemon (one keeper + unix socket per host)
bin/ssh-unlock    non-interactive ssh-agent unlock
systemd/ssh-agent.service
install.sh
```

## 30-second quick start

```sh
git clone https://github.com/SQL0106/agent-tools.git && cd agent-tools
./install.sh --agent          # install bin/* (symlinks) + enable the persistent ssh-agent

# then you can:
rsh linux-host 'uname -a'
wsh win-host '$PSVersionTable.PSVersion.ToString()'
rsh --sess linux-host 'cd /var/log; pwd'   # the next command is still in /var/log
```

`install.sh` prints a suggested `Host *` block to append to `~/.ssh/config` (with ControlMaster enabled a single ssh call drops from ~227 ms to ~15 ms) and a reminder to create `~/.ssh/cm`.

## Which one to use

| Scenario | Use | Typical latency |
|---|---|---|
| Single command on Linux | `rsh host '<cmd>'` | ~33 ms |
| **Any command on Windows** | **`wsh host '<pwsh>'`** (goes through the persistent sess session by default) | **~70-120 ms** |
| Force one-shot ssh on Windows | `wsh --direct host '<pwsh>'` | handshake 0.4 s–30 s |
| Switch interpreter on Windows (5.1 / cmd) | `wsh --shell ps5 host '<ps>'` / `wsh --shell cmd host '<cmd>'` | ps5 ~370 ms / cmd ~90 ms |
| Query the remote default interpreter | `wsh kind host` (`--reset` re-probes) | ~0.5 s first time, then 3 ms (cache read) |
| Need `cd`/env/functions preserved (Linux) | `rsh --sess host '<cmd>'` | ~45 ms per command |
| Whole local script | `rsh -f host ./script.sh` / `wsh -f host ./script.ps1` | one command |
| Entering a droidspaces container (container runs sshd) | `rsh <the container's own alias>` (e.g. `ctr-host`) | ~90 ms |
| Entering a droidspaces container (no sshd in the container; legacy wrapper fallback) | `rsh -C host '<cmd>'` (single-container auto-probe; mapping/`-c` can pin it, but `-c` is deprecated) | 90–300 ms |
| Interactive login | `rsh host` / `wsh host` | — |
| Native shell (zsh/fish) | `rsh -n host '<cmd>'` | ~33 ms |

**Hard rules (do not improvise):**
1. Target is Windows → **write only `wsh`**; never hand-write `ssh host 'powershell ...'`: nested child-process exit codes get swallowed into 1.
2. Target is Linux → single command `rsh`; to keep state or run several commands in a row → `rsh --sess`.
3. `wsh` uses sess by default. **Its only failure mode is a stale keeper** (symptom: tens of seconds per command, as much as 147 s measured). Diagnosis takes two steps: run `sess run <host> 1` twice and compare the second timing → if slow, rebuild with `sess stop <host>` and try once more. **Do not fall back to bare ssh because of this.**
4. If it feels slow or behaves oddly → `sess stop <host>` to rebuild it, then measure again; do not fall back to bare ssh.
5. For batches or long scripts prefer `-f <script>` instead of stuffing dozens of lines onto the command line (20 KB limit).

## rsh

```sh
rsh host 'uname -a'                   # remote side forced to parse with bash --noprofile --norc
rsh host                              # interactive, exec bash -l
rsh -f host ./script.sh               # feed a local script to remote bash -s, zero escaping
printf 'ls -l' | rsh -f host -        # same as above, read from stdin
rsh -s host 'journalctl -n 20'        # prepend sudo -n to the user command (single command only, pair with a NOPASSWD subset)
rsh -n host 'echo $ZSH_VERSION'       # keep the shell untouched, use the remote native zsh/sh
rsh --sess host 'cd /etc; pwd'        # go through the persistent session
rsh --sess -f host ./script.sh        # send a whole script into the persistent session
rsh -H host 'echo $PATH'              # force the host shell, ignore the container mapping (the host is the default anyway)
rsh -C host 'uname -a'                # explicitly enter a droidspaces container (legacy wrapper; when the container has no sshd)
rshc host 'uname -a'                  # shorthand for rsh -C (container entry only)
```

How it works: the command is `base64 -w0`-encoded locally, so the remote side only receives a base64 string:

```sh
if command -v bash >/dev/null 2>&1; then
    bash --noprofile --norc -c 'eval "$(printf %s <B64> | base64 -d 2>/dev/null || ... -D)"'
else
    sh -c '...'
fi
```

So the "strip one layer of quotes locally, then another remotely" problem **never exists**, and if the remote has no bash it automatically falls back to sh.

`-s` simply prepends `sudo -n ` to the user command (not `sudo -n bash -c` — sudoers authorizes by command path, so that would inevitably fail). Therefore `-s` accepts **single commands only**: an unescaped `;`, `&&`, `|` or newline exits 2 immediately and suggests `rsh -f` instead (write `sudo -n` yourself inside the script). Older versions only added sudo to the first segment of compound commands, mixing `sudo: a password is required` with subsequent output and making misdiagnosis easy — that ambiguous behavior has been removed. The escaped semicolon in `find ... \;` is still allowed.

> The guard is **conservative**: no shell parsing happens locally, so single commands with `;`/`|`/`&&` inside quotes such as `grep 'a|b'` are also blocked (exit 2); **this is intended behavior, not a bug**. Rationale and workarounds are in [Known limitations](#known-limitations).

Two more things are handled in the same remote command (**no extra ssh round trip**):

- **PATH**: non-`-n` mode prepends `$HOME/.local/bin` (when it exists) to PATH, so self-installed tools no longer hit `command not found`. `-n` leaves the remote native shell semantics untouched.
- **ssh-agent self-healing**: when the command text mentions `git` / `ssh` / `scp` / `sftp` / `rsync`, run `ssh-add -l` once (~+10 ms):
  - rc=0: agent is ready, proceed;
  - rc=1: agent is alive but has no identities → call `~/.local/bin/ssh-unlock`, borrowing `bash -ic` to pick up `SSH_PASS` from the login environment if needed;
  - rc=2: stale socket / dead agent → `rm -f` the stale socket → `systemctl --user restart ssh-agent` (`ssh-agent -a` when systemd is absent) → wait for the agent, then unlock.

  Failures always degrade silently (the command still runs), printing one diagnostic line on stderr. Controls: `RSH_AGENT=auto|always|off` (default `auto`; `off` means neither local nor remote is touched), `RSH_NO_AGENT_FIX=1` disables it entirely. The passphrase lives only in the remote login environment, never on the command line, never on disk. An `SSH_AUTH_SOCK` pointing at a forwarded agent is never deleted or restarted.

  **Auto-detection has boundaries** (deliberate trade-off, not a defect): it only recognizes `git`/`ssh` and similar words in the command text, does not probe when `rsh -f host -` reads from stdin, and remote unlocking still depends on `SSH_PASS` in the login environment. Details and workarounds (`RSH_AGENT=always`) are in [Known limitations](#known-limitations).

This is also the real cause of "remote `git clone` mysteriously fails with `Permission denied (publickey)`": the agent is dead but `~/.ssh/agent.sock` still exists, and `IdentityAgent` in `~/.ssh/config` points at that dead socket.

### droidspaces container direct access

When running Linux containers on an Android device with [droidspaces](https://github.com/ravindu644/Droidspaces-OSS), there are two ways into the container: **if the container runs its own sshd, connect straight to its alias** (preferred); if it does not, the legacy `rsh -C` wrapper can feed commands into the container so you need not type `droidspaces run` in the host shell first. (The `-c` container option is **deprecated**; install and configure sshd inside the container and use a dedicated alias instead.)

**Plain `rsh host` always stays on the host shell** (Android's ksu/ksutools shell) and never probes; entering a container must always be explicit. Three options:

1. **The container runs its own sshd** → give it a dedicated ssh alias (different port) and connect directly, e.g. `rsh ctr-host`. This is the preferred path: `scp`, `--sess` and full ControlMaster semantics all work, and it is the fastest (~90 ms).
2. **`rsh -C host '<cmd>'`** (shorthand `rshc host '<cmd>'`, fully equivalent) — the legacy/compat wrapper: explicitly requests container entry. Uses the mapping file when present, otherwise probes `droidspaces` and the container list on the host (a single container is entered directly, result cached). If probing fails it reports a clear error and never silently falls back to the host.
3. **`rsh -c '<container>' host '<cmd>'`** — **DEPRECATED**: names the container inline, taking precedence over the mapping file. Prefer option 1 (sshd inside the container + a dedicated SSH alias); `-C`/`rshc` remains available as the legacy/compat wrapper.

Mapping file `~/.config/sshkit/containers` (`SSHKIT_CONTAINERS` overrides the path) pins "which container to enter per machine":

```sh
# <host> <whitespace> <container> [<TAB> <absolute droidspaces path>]
# container names may contain spaces (taken to TAB or end of line, no quotes); a leading # is a comment
linux-host    debian-13
android-host  debian-13<TAB>/data/local/Droidspaces/bin/droidspaces
```

**The mapping only applies when entering a container** (`-C`, `RSH_CONTAINER`, or `RSH_AUTODETECT=1`); plain `rsh android-host` does not read it.

```sh
rsh -C android-host 'cat /etc/os-release'   # enter the container and execute
rsh -C -f android-host ./script.sh          # feed a script to bash -s inside the container (stdin also works)
rsh -C android-host                         # interactive entry into the container (bash -l, reads /etc/profile)
rsh -c 'debian 13' android-host 'id -u'     # explicit for multiple containers/renames (no quotes even if the name has spaces; -c is deprecated)
rsh containers android-host                 # read the droidspaces path and container list, and refresh the cache
rsh -C -R android-host 'id -u'              # ignore the cache and re-probe
```

Expands to (container name and binary path are single-quoted, the command still travels as base64, zero quote escaping):

```sh
ssh -T android-host "/data/local/Droidspaces/bin/droidspaces -n 'debian-13' run -- bash --noprofile --norc -c 'eval \"\$(printf %s <B64> | base64 -d)\"'"
```

- **Resolution order** (only when container entry is needed): `-c` (deprecated)/`RSH_CONTAINER` → mapping file → cache (`-R` skips it) → live probe.
- **Several containers are never guessed**: without a mapping and without `-c`, it lists candidates and exits 2, suggesting a mapping or `-c`.
- **Container names may contain spaces** (e.g. `debian 13`); do not quote them. In the mapping a TAB separates the optional droidspaces path.
- **No host preamble**: the container has no `~/.local/bin/ssh-unlock` and no agent socket, so PATH/agent self-healing is skipped entirely.
- `RSH_DROIDSPACES` overrides the binary path (default `/data/local/Droidspaces/bin/droidspaces`), and the mapping file can also give a per-machine path.
- `RSH_AUTODETECT=1` restores the old automatic mode: plain `rsh host` probes too and enters automatically when there is exactly one container. Off by default to avoid accidental container entry.
- **`--sess` is incompatible with container wrapper mode**: the keeper is a persistent shell on the host, so the combination exits 2 with a hint (drop `--sess`, or use the container sshd alias instead).
- When the container already runs its own sshd, **prefer connecting to that alias**: `scp` and `--sess` all work, and it is faster than spawning `droidspaces run` every time; the wrapper mode described in this section is only the legacy/compat fallback for containers without sshd.
- **Port coexistence**: if the container network is `net_mode=host` (shares the netns with Android), the container sshd and Android's sshd cannot use the same port. A common layout is Android on 8022 and the container on 22 (or the reverse: give the container 2222 and an alias). If Android's ssh already occupies 22 on some machine, the container sshd will not start — either change the container sshd port or use the `rshc` wrapper (which does not depend on port 22 at all).
- **Container autostart**: the sshd in the container is its own systemd service (`ssh.service`), so without the container there is no port 22. To keep direct access working after a phone reboot, set `run_at_boot` to `1` in that container's `container.config` (droidspaces' Magisk service starts these containers automatically after boot once the network is ready; log at `/data/local/Droidspaces/Logs/boot-module.log`). Back up the file before editing.

#### Accounts in the container: separate user and root entry points

When a container has both a normal user and root, **do not use one alias for both identities**. Give the same machine two aliases and choose by "what you need to do", not by "whether it connects":

| Alias (example) | Login account | Purpose |
|---|---|---|
| `ctr-host` (the container's own sshd, e.g. :22) | normal user (e.g. `<user>`, `HOME=/home/<user>`) | daily: writing code, installing user-level tools, running agents |
| `ctr-host-root` (same IP/port, `User root`) | `root` | system-level: apt/dnf, `systemctl`, writing to `/etc`, `/root` |
| `android-host` (host shell, e.g. :8022) | `root` (the Android side usually only has root) | host: `droidspaces`, KernelSU, Android's own configuration |

Key points:

- **A normal user usually has no passwordless sudo**. Do system-level work directly via `ctr-host-root` (root login), not via `sudo`; `rsh -s` fails in such an environment because sudoers is not authorized.
- **Passwordless login relies on per-account `~/.ssh/authorized_keys`**, not passwords: each account in the container has its own (`/home/<user>/.ssh/authorized_keys`, `/root/.ssh/authorized_keys`). If only root's is configured, the normal-user alias gets `Permission denied (publickey)` — the key is not installed for that account, not a tool problem.
- **The wrapper mode of `rsh -C host` executes `droidspaces run` as host root**, so inside the container you are root by nature; that is different from logging in as a normal user over the container sshd. For user-level work connect to `ctr-host`; use `-C` (or `rsh -c <container>`, deprecated) only when you need root and do not want another alias.
- **No private keys, passphrases or real addresses in docs/scripts**: aliases stay only in the local `~/.ssh/config`, and repo examples always use `linux-host` / `android-host` / `ctr-host`.

**Cross-machine callbacks (container → host) drift when using an IPv6 alias**: the phone's public IPv6 is dynamically assigned by the carrier and **will change**. Treat the measured value of `ip -6 addr show scope global` on the host as authoritative, and after changing it **sync all three places** (host `~/.ssh/config`, the `server-v6` alias inside the container, and `server-v6` on the local machine/other jump hosts) — updating only one yields "worked yesterday, times out today". Verification is result-only: `ssh -o BatchMode=yes server-v6 hostname` must return the expected hostname; for container → host use a normal username (`<user>@`), since `root@` may be rejected by `authorized_keys`/`PermitRootLogin`.

## wsh

Prerequisite: the remote OpenSSH Server's default shell can be any of **pwsh 7 / Windows PowerShell 5.1 / cmd.exe** (registry `DefaultShell` setting). `wsh` probes and caches it on first connection, and interpreters can also be switched explicitly.

```sh
wsh win-host '$PSVersionTable.PSVersion.ToString()'   # default shell (auto-probed)
wsh win-host 'Get-ChildItem C:\ | Select-Object -First 3'
wsh -f win-host ./script.ps1
wsh -f win-host - < ./script.ps1
wsh --sess win-host '"cwd=" + (Get-Location).Path'

wsh kind win-host                 # probe the remote default interpreter: pwsh / ps5 / cmd
wsh kind --reset win-host         # drop the cache and re-probe
wsh --shell ps5 win-host 'Get-WmiObject Win32_OperatingSystem'
wsh --shell cmd win-host 'dir /b C:\'
wsh --cmd win-host 'echo %COMPUTERNAME%'     # equivalent form
```

The command the remote receives looks like `& ([scriptblock]::Create([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('<b64>'))))` — the command line contains no double quotes and starts no child process.

> **Do not write a `.ps1` file and run it with `powershell.exe -File`.** `wsh` never writes files at all; scripts are fully inline: on an interactive desktop `powershell -File` pops up a blue window that people can see, whereas `wsh` goes through ssh's session 0 with no window at all. For multiple lines, just feed stdin:
>
> ```sh
> wsh win-host -f - <<'PS'
> Get-ChildItem C:\ | Measure-Object
> "done"
> PS
> ```
>
> Only scripts above the ~20 KB command-line limit need a file (`scp` to Windows); execution still goes through `wsh host '& C:\path\x.ps1'` — still windowless.

### Interpreter detection and switching

Whichever of the three the remote `DefaultShell` is, usage is unaffected; `wsh` probes once, caches, and then chooses the cheapest execution path for the target interpreter:

| Target (`--shell`) | Remote default shell | How it actually runs | Extra cost |
|---|---|---|---|
| `auto` / `pwsh` | pwsh 7 | default shell runs the scriptblock **in-process** | 0 |
| `auto` / `ps5` | 5.1 | default shell runs the scriptblock **in-process** | 0 |
| `auto` / `cmd` | `cmd.exe` | raw command text sent directly (after folding multiple lines) | 0 (falls back to one-shot ssh) |
| `pwsh` | ps5 / cmd | `pwsh.exe -NoProfile -EncodedCommand <base64>` child process | ~300 ms |
| `ps5` | pwsh / cmd | `powershell.exe -NoProfile -EncodedCommand <base64>` child process | ~300 ms |
| `cmd` | pwsh / ps5 | `& cmd.exe /d /c '<text>'` child process | ~20 ms |

When you really need to switch:

- Old cmdlets that only exist in .NET Framework (`Get-WmiObject`, some AD/Exchange modules) → `--shell ps5`.
- To verify `DefaultShell` behavior itself, or to run `.cmd` batch files → `--shell cmd` (note that `goto`/labels are unavailable due to folding; see above).
- When pwsh 7 and 5.1 have different module versions installed → specify explicitly instead of relying on auto-detection.

Cache and diagnostics: `~/.cache/wsh/<host>.shell` contains just `pwsh` / `ps5` / `cmd`; after changing the machine's version (e.g. pwsh 7 installed but `DefaultShell` is still `cmd.exe`), re-probe with `wsh kind --reset <host>`. A failed probe prints two diagnostic lines (including the `DefaultShell` registry fix command) and exits 3.

- **Interpreter**: `--shell auto|pwsh|ps5|cmd` (default auto = follow the remote default shell). Aliases: `--pwsh`/`--ps7`, `--ps5`/`--powershell`, `--cmd`.
  - Target == default shell → in-process execution, fastest (pwsh ~70 ms per command); cross-interpreter goes through a child process, see the table in the previous section.
  - cmd under a PowerShell default shell is wrapped as `& cmd.exe /d /c '<text>'`; when the default shell itself is cmd, the raw text is sent directly (sess is unsupported there, automatically falling back to one-shot ssh).
  - Child-process execution **does not share session state** (`cd`, `$env:` are not preserved); for state across commands, write the whole thing as a `-f` script and run it in one go.
- **Multi-line cmd**: `cmd /c` only runs the first command line, so `wsh` folds multiple lines into ` & ` joins (thus `goto`/labels are unavailable).
- **Exit codes**: an explicit `exit` at the end checks `$?` first and then `$LASTEXITCODE`, returning non-zero as-is; cmd uses the `cmd /c` exit code.
- **Encoding**: output is always forced to UTF-8, so CJK is always readable (measured on a Chinese Windows with `chcp 936`: `d6d0cec4` GBK mojibake → `e4b8ad` UTF-8).
  - pwsh 7: pipeline output is already UTF-8 no-BOM, so only `$PSStyle.OutputRendering="PlainText"` is set to remove ANSI (setting `Console::OutputEncoding` again would cost ~280 ms extra).
  - PS 5.1: **every path** first injects `[Console]::OutputEncoding` / `$OutputEncoding` = UTF-8 (including the fast path where the default shell is 5.1), so scripts never need to write those two lines themselves.
  - cmd: `chcp 65001>nul` is prepended when the command contains non-ASCII; a few old programs that completely ignore the console code page still emit GBK — fall back to `| iconv -f GBK -t UTF-8`.
  - Pure ASCII commands trigger no extra action and pay no cost.
- **Local ssh-agent**: same scheme as `rsh` — inline `ssh-add -l` first (~6 ms), and if healthy it does not fork `ssh-unlock` (saving ~25 ms); on `rc=2` (stale socket / dead agent) it does `rm -f` + restart + unlock in place, and if that still fails prints one diagnostic line on **stderr**. It never deletes/restarts an `SSH_AUTH_SOCK` pointing at another (forwarded) agent. Controls: `WSH_AGENT=auto|off` (default auto), `WSH_NO_AGENT_FIX=1`.
- **Limit**: about 20 KB after base64 (Windows command-line length limit). `scp` larger scripts first.

On Windows **Git Bash is not needed**, and **do not** use `ssh win-host 'powershell -Command ...'`: nested child-process exit codes get swallowed into 1.

## sess

One keeper daemon per host holds a single `ssh -T`; the remote side is a loop reading stdin, one line per `<token>:<base64 script>`, and after execution writes a `__END__<token>:<rc>` sentinel **once to stdout and once to stderr**. The local client talks over a unix socket (`~/.cache/sess/<host>.v3.sock`) using length-prefixed frames: `O`=stdout, `E`=stderr, `R`=4-byte exit code.

```sh
sess run host '<cmd>'          # auto-start the session
sess run --new host '<cmd>'    # rebuild the session first
sess run -v host '<cmd>'       # print diagnostics such as "starting session / rebuild due to old code"
sess list                      # host / kind / pid / whether it is running
sess stop [host]               # close (omitting the host = all)
sess kind [--reset] <host>     # whether the remote is posix or windows
```

State-preservation semantics: commands are `eval`'d at the **top level** on the remote side, so `cd`, `export` and function definitions stay in the session; `exit` kills the remote shell (returns 255) and the next call rebuilds it automatically — this is expected behavior.

### Why two sentinels

`stdout` and `stderr` are two independent pipes with no ordering guarantee. If the end marker were written only on stdout, late-arriving stderr would be lost (early versions did occasionally drop stderr). Now each stream gets its own copy, the keeper waits until both streams have seen their sentinel before finishing, and rc is taken from stdout; there is also a 0.3 s grace period so that user code doing `exec 2>&1` cannot hang the session when the stderr sentinel never appears.

### Why not mosh / ControlPersist

- ControlMaster saves the **handshake** (227 ms → 15 ms), but every command still has to start a shell on the remote side: on Windows that is the 380 ms.
- mosh targets interactive TUIs and does not fit "grab output + grab exit code + no tty" batch scenarios, and Windows support is essentially nonexistent.
- sess keeps the shell **alive instead of exiting**, saving on both sides; the price is managing a daemon yourself (socket races, source updates, type probing — all listed below).

## ssh-unlock

The persistent agent's socket is provided by `systemd/ssh-agent.service` (`ExecStart=/usr/bin/ssh-agent -D -a %h/.ssh/agent.sock`). But **if the private key has a passphrase, the agent is empty after a restart** and it must be typed every time.

`ssh-unlock` is idempotent: exit if the socket does not exist; exit if `ssh-add -l` succeeds; otherwise use `$SSH_PASS` + `~/.ssh/askpass.sh` for a non-interactive `ssh-add` (`setsid -w`, ensuring it returns only after loading completes). The passphrase passes through environment variables only and is never written to any file.

Hook into shell startup (end of `~/.bashrc` / `~/.zshrc`):

```sh
export SSH_ASKPASS="$HOME/.ssh/askpass.sh"
export SSH_ASKPASS_REQUIRE=force
command -v ssh-unlock >/dev/null 2>&1 && ssh-unlock
```

`~/.ssh/askpass.sh` is just two lines, mode 700:

```sh
#!/bin/sh
echo "$SSH_PASS"
```

## Performance

Client aarch64 / Debian 13 (low-power ARM host), minimum of 6–10 runs:

| Operation | Latency |
|---|---|
| local `bash -c true` (baseline) | 2.9 ms |
| `ssh linux-host true` (ControlMaster reuse) | 14.9 ms |
| `ssh -o ControlMaster=no linux-host true` | 226.8 ms |
| `sess run linux-host true` | 43.9 ms |
| `rsh linux-host true` | 33.1 ms |
| `ssh win-host '1'` (bare pwsh startup) | 399 ms |
| `ssh win-host '1'` (before adding a non-interactive guard to the profile) | 1250 ms |
| `sess run win-host '1'` | **47.2 ms (8.7×)** |
| `wsh --sess win-host '1'` | 59.2 ms |
| `rsh -C android-host true` (droidspaces wrapper) | 90–92 ms |
| `rsh ctr-host true` (the container's own sshd + ControlMaster) | ~90 ms |

## Installation

```sh
./install.sh                     # install bin/* as symlinks into ${AGENT_TOOLS_BIN:-~/.local/bin}
./install.sh --agent             # plus the systemd user unit, enabled with --now
./install.sh --dry-run           # print what would be done only
./install.sh --check             # check consistency only (exit 0 when consistent)
AGENT_TOOLS_BIN=/usr/local/bin ./install.sh   # change the install directory (old name SSHKIT_BIN still supported)
```

Installation uses symlinks; edit tools in this repo. Pre-existing files with the same name are backed up first to
`~/.local/bin/.bak-agent-tools-<YYYYMMDD>/`.

**Installing on another Linux host or container** (e.g. a remote Debian or a droidspaces container): `git clone` this repo on the target machine, install into `~/.local/bin`, and make sure that directory is on `PATH`:

```sh
git clone https://github.com/SQL0106/agent-tools.git ~/agent-tools
cd ~/agent-tools && ./install.sh
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc
```

Having a copy installed on the local machine / remote / container helps: `rsh` can hop again from inside a container (`rsh linux-host`, `rshc android-host`) without routing back through the host machine.

The matching `~/.ssh/config` (ControlMaster is the key to "15 ms per command"):

```
Host *
    IdentityAgent ~/.ssh/agent.sock
    AddKeysToAgent yes
    ControlMaster auto
    ControlPath ~/.ssh/cm/%C
    ControlPersist 30m
    ConnectTimeout 15
    StrictHostKeyChecking accept-new
```

The first time you need `mkdir -p ~/.ssh/cm && chmod 700 ~/.ssh/cm`.

Uninstall: delete the symlinks under `~/.local/bin` that point into this repo (`rsh rshc wsh sess ssh-unlock`), run `systemctl --user disable --now ssh-agent`, then remove `~/.cache/sess`, `~/.cache/wsh`, `~/.cache/sshkit`.

## Remote requirements

| Target | Requirements |
|---|---|
| Linux / Android / macOS | OpenSSH Server; bash is preferred (otherwise it falls back to sh, and `rsh -n` uses the native shell directly) |
| Windows | OpenSSH Server (`Add-WindowsCapability -Online -Name OpenSSH.Server*`); set the default shell to PowerShell 7 (`New-ItemProperty ... DefaultShell`); Git Bash not needed |

## Known limitations

All six items below are **deliberate trade-offs or not-yet-verified boundaries**, not bugs to be fixed. If you ever catch yourself asking "why isn't this supported", read this section first.

### 1. Remote unlock depends on `SSH_PASS` exported by `~/.bashrc`

`ssh-unlock` uses `$SSH_PASS` to run `ssh-add` automatically, and `SSH_PASS` is usually only written in `~/.bashrc`, which non-interactive shells do not read, so the remote preamble of `rsh` degrades to `bash -ic 'ssh-unlock'`.

- **Cost**: only paid (0.5–0.9 s) when the agent is actually missing identities (see item 2).
- **On machines where the passphrase source is a keyring / secret service** (`pass`, `secret-tool`, 1Password CLI, etc.): unlocking fails, `rsh` prints one hint line and runs the command anyway.
- This is a direct consequence of "passphrases must not enter the command line or be written to disk" — without putting the passphrase on the remote command line there is no other way to pass it.
- Workarounds: also export `SSH_PASS` in the remote non-interactive environment (e.g. `~/.profile`), or keep that machine's ssh-agent persistent and pre-unlocked.

### 2. `bash -ic` is slow and depends on `.bashrc` being loadable non-interactively

- Only triggered on the **failure path** (agent dead / no identities); never on the healthy path.
- If `.bashrc` is extremely slow or needs interactive input (such as `read -p`), unlocking times out / hangs, eventually degrading to "print one hint line, run the command anyway".
- To make `bash -ic` faster, add a non-interactive early-exit guard at the top of `.bashrc`.

### 3. Trigger detection relies on a regex over the command text

`(^|[^[:alnum:]_.-])(git|ssh|scp|sftp|rsync)([[:space:]]|$|-)` — a hard-coded text match.

- ✅ `/usr/bin/rsync …`, `sudo git clone …`, `git-lfs …` all match.
- ❌ Indirect calls via variables/aliases do not match: `R=git; $R clone`, `eval "$cmd"`, or the inner command of `sh -c 'git clone …'`.
- Workaround: **`RSH_AGENT=always`** probes unconditionally (fixed +10–15 ms per command), or simply keep the agent persistent and pre-unlocked.

### 4. `rsh -f host -` (stdin) does not probe by default

The script must be read into memory before a packet can be sent, and before reading there is no way to tell whether it contains `git`/`ssh`, so stdin mode skips probing by default.

- Workaround: `RSH_AGENT=always rsh -f host - < script.sh`.
- `-f host file` with a path and normal command mode are unaffected (they are classified as in item 3).

### 5. `-s` blocks single commands with `;` / `|` / `&&` inside quotes

Example: `rsh -s host "grep -E 'a|b' /var/log/x"` → exit 2.

- Cause: no shell parsing happens locally, so it cannot tell "operator" from "character inside quotes". Allowing quoted operators requires covering nested quotes, `\` escapes, `awk '{print $1}'`, here-documents and so on; one misjudgment would hand a compound command to `sudo -n` as if it were a single command — that is the genuinely dangerous direction.
- Trade-off: **better to block too much than to let something through**. A false block only costs "use `-f` instead"; a false pass corrupts sudo semantics.
- Ways out: `rsh -f host script.sh` (write `sudo -n` yourself in the script), or split the mode into two commands.

### 6. Platform coverage: Linux and Android tested, macOS / Windows untested

- **Linux (Debian 13, aarch64 mainline kernel + x86_64 host)**: measured; `dash` / `bash` / `zsh` syntax checks pass.
- **Android (an Android 16 device + KernelSU, static OpenSSH on 8022)**: measured — normal commands, `-f` (quoted/piped scripts), `-f -`, `--sess` (cwd preserved across commands), `-n` all work; 69–173 ms per command.
  - The remote has **no bash**, so it automatically falls back to `/system/bin/sh` (mksh derivative); the `base64 -d` + `eval` path works.
  - No `systemctl --user` and no `sudo`: the agent preamble only acts when the socket/unit exists, and here neither exists → keywords like `git` hit a **silent skip**; `rsh -s` yields `sudo: inaccessible or not found` (rc 127) — that is a missing environment, not an `rsh` problem.
  - `$HOME/.local/bin` generally does not exist → the PATH preamble is naturally a no-op (this branch has been verified in isolation with `env -i`).
- **macOS**: untested. The preamble uses only POSIX builtins + `ssh-add` + `sleep` and does not rely on `/proc`, so in theory it works.
- **Windows (Windows 10 19044 + pwsh 7.6.9 + 5.1.19041)**: `wsh` measured — default (pwsh/sess), `--shell ps5`, `--shell cmd`, `--pwsh`, `-f`/`-f -`, `--direct`, exit-code propagation (including cmd `exit /b`), quotes and CJK, `wsh kind` probe/cache/`--reset` all work.
  - Per-command latency: default pwsh 66–96 ms, cmd 85–98 ms, ps5 332–408 ms (process startup cost), `--direct` about 0.7 s.
  - Known limitations: in sess mode, `exit` in a command kills the persistent shell (rc=255, rebuilt automatically next time); cross-interpreter execution does not preserve `cd`/`$env:`; multi-line cmd is folded into ` & ` (`goto`/labels unavailable).

## Troubleshooting

| Symptom | Cause / handling |
|---|---|
| `sess run` returns 255 | The previous command contained `exit` and the session is dead; running it again rebuilds automatically |
| `sess run` immediately returns rc=1 with **zero output** | Type cache poisoning (an early failed probe was stored as `windows`) → `sess kind --reset <host>`; check `~/.cache/sess/<host>.v3.log` for `write failed: BrokenPipeError` |
| A host suddenly goes from 45 ms to hundreds of ms | `sess` source changed but the old keeper is still serving; a source `mtime:size` fingerprint mismatch retires it automatically, and if that still does not help run `sess stop <host>` |
| `cd`/environment variables "mysteriously disappear" | Several keepers once raced for the same socket (fixed with a pid file + `flock`); confirm `sess list` shows only one pid per host |
| `sess run` reports `No route to host` | The peer machine is off/unreachable — not a tool problem; verify with `ping` |
| CJK mojibake | On Windows check `$PSStyle.OutputRendering`/encoding settings; on Linux check `LANG` |
| `wsh` reports "cannot determine the default shell of <host>" | The remote `DefaultShell` is unusable or OpenSSH is unreachable; re-probe with `wsh kind --reset <host>`, or specify the interpreter directly with `wsh --shell cmd\|ps5\|pwsh` |
| Remote `sess: command not found` | Old versions' PATH did not include `~/.local/bin`; this version prepends it automatically in non-`-n` mode — if it still fails, confirm `~/.local/bin` actually exists remotely |
| Remote `git`/`ssh` reports `Permission denied (publickey)` | The remote ssh-agent is dead while `~/.ssh/agent.sock` is still a stale socket. `rsh` fixes this automatically when commands involve git/ssh (see above); when disabled by `RSH_AGENT=off` / `RSH_NO_AGENT_FIX=1`, do it manually: `rm -f ~/.ssh/agent.sock && systemctl --user restart ssh-agent && ssh-unlock` |
| `rsh -s` reports "single command only" | For compound commands (`;` `&&` `|`) use `rsh -f <host> <script>` and write `sudo -n` yourself in the script |

State and caches:

```
~/.cache/sess/<host>.v3.{sock,pid,kind,log}   keeper socket / pid / kind / log
~/.cache/sess/<host>.{sig,lock}               source fingerprint, startup mutex
~/.cache/wsh/<host>.shell                     remote default interpreter probed by wsh (pwsh|ps5|cmd)
~/.ssh/cm/<hash>                              ControlMaster reuse socket
```

When changing the `sess` protocol, bump `PROTO` (currently `.v3`) so old keepers' socket names stop matching.

## Pitfalls (all already handled in code)

- **The remote login shell may be zsh**, while models/scripts assume bash by default (`${a%%b}`, `[[ ]]`, arrays, `set -e` behavior all differ) → `rsh`/`sess` always explicitly `exec bash --noprofile --norc`; only `rsh -n` uses the native shell.
- **Nested `powershell`/`cmd` exit codes on Windows are always swallowed into 1**; only an in-process `exit` propagates, and `powershell -Command -` reading stdin also gives rc=1 → `wsh` only lets the default shell execute in-process.
- **Non-interactive ssh sessions also load Windows' `$PROFILE`** (oh-my-posh, Terminal-Icons wrap `Get-Item`/`Get-ChildItem` as functions): error messages include profile line numbers and each command costs ~500 ms more → add the guard `if ([Console]::IsOutputRedirected) { return }` to the profile.
- **PowerShell `$?` trap**: after dot-sourcing a nested scriptblock, `$?` is always True (it only reflects the dot-source itself) → `sess` appends a line after the user code to capture `$?`/`$LASTEXITCODE`, and resets `$LASTEXITCODE` before every command.
- **`exit` kills the persistent shell** (rc=255); it is rebuilt automatically next time.
- **Keepers racing for the same socket**: when `serve()` unconditionally `unlink`s and re-binds, a second keeper steals the socket, and when the old keeper exits it deletes the new socket → fixed with a pid file + `flock` + verifying the pid before deleting.
- **Source changed but old keeper still serving** (45 ms suddenly becomes hundreds of ms) → `<host>.sig` stores the source `mtime:size` fingerprint; a mismatch retires and rebuilds automatically.
- **Type cache can be poisoned**: a failed probe used to be silently stored as `windows`, after which the Linux machine was poked with the pwsh protocol (rc=1 and zero output) → failed probes are no longer cached, and `sess kind --reset <host>` is available.
- **Write-pipe failures are not silently swallowed**: when the remote is dead, `stdin.write` raises `BrokenPipeError`, and `run()` kills and respawns to retry once instead of throwing the error at the caller.
- **`sess stop` once waited 30 s**: on Linux, closing the listening socket from another thread does not wake a blocked `accept()` → switched to `settimeout(0.25)` polling a flag, now 0.13 s.

## License

Personal tools, WTFPL.
