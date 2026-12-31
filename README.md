# agent-tools

Single repository for self-written agent tools: remote execution, session search, privileged calls, and opencode/Claude maintenance scripts.
Everything is a single-file CLI (POSIX sh / bash / Python 3 standard library) with no third-party dependencies.

> Formerly `sshkit` (the SSH part is fully preserved; details in [`docs/ssh.md`](docs/ssh.md)).

## Tool overview

| Tool | What it does | Details |
|---|---|---|
| `rsh` | Single-command pass-through to Linux/Android targets (base64 transport, forced bash, agent self-healing, container access) | [docs/ssh.md](docs/ssh.md#rsh) |
| `rshc` | Thin wrapper around `rsh -C`: legacy/compat path into a droidspaces container | [docs/ssh.md](docs/ssh.md#droidspaces-container-direct-access) |
| `wsh` | Windows targets (auto-detects pwsh 7 / 5.1 / cmd, propagates exit codes, uses sess by default) | [docs/ssh.md](docs/ssh.md#wsh) |
| `sess` | One persistent remote session per host, keeps `cd`/env, ~45 ms per command | [docs/ssh.md](docs/ssh.md#sess) |
| `ssh-unlock` | Idempotently unlocks the persistent ssh-agent (passphrase only via environment) | [docs/ssh.md](docs/ssh.md#ssh-unlock) |
| `sudo-run` | Single entry point for privileged commands; passphrase only via stdin, rc-based verification | [docs/sudo-run.md](docs/sudo-run.md) |
| `session-search` | Read-only search of local opencode sessions (list/search/show/tree, `--json`) | [docs/session-search.md](docs/session-search.md) |
| `och` | Legacy opencode (v1) session query script (use `session-search` for new databases) | — |
| `mcpctl` | Enable/disable Claude Code user-level MCP servers (active ↔ parked) | `mcpctl --help` |
| `oc-update` | Update opencode itself and its plugins (npm global and standalone binary installs); `hold` keeps the current opencode version while plugins still update, `unhold` resumes updates | `oc-update --help` |
| `dsh-update` | Update DeepSeek Harness (DSH) itself and its profile plugins; `hold` keeps the current DSH version while plugins still update, `unhold` resumes updates | `dsh-update --help` |
| `oc-pair` | Generate local / LAN / public IPv6 pairing links for the opencode server | [docs/oc-pair.md](docs/oc-pair.md) |
| `dsh-pair` | Pair with DeepSeek Harness WebUI: start/restart `dsh-web`, warn on missing relay listeners, print verified tokenized links | [docs/dsh-pair.md](docs/dsh-pair.md) |
| `net-verify` | Local network configuration self-check (TUN/mihomo selector/DNS/mirror HTTP); `--quiet` works with a timer | [docs/net-verify.md](docs/net-verify.md) |
| `sync-obsidian` | Obsidian vault Git sync: commit, fetch/rebase or merge, push; read-only `--status`/`--dry-run`, `--json` | [docs/sync-obsidian.md](docs/sync-obsidian.md) |

`oc-update` is the single updater for opencode on every host, including the npm-global layout on Fedora. Do not keep a separate `sudo npm update` in an `upgrade` shell alias: it mutates the npm-global package independently of `oc-update`, so `hold` has no effect on that path (`oc-update` also derives the npm `--prefix` correctly from the global package directory). The active binary is resolved from `PATH` (first executable whose version can be read, ignoring shell aliases and nonexistent/non-executable `~/.opencode/bin/opencode` leftovers); `OC_BIN` overrides only when it points to an executable file.

`androidctl` / `apkcap` / `capdb` live in separate repositories and are not part of this one. Third-party tools (pnpm/uv/nmap etc.) are not vendored either.

## MCP server

`mcp/<name>/server.py` holds MCP servers (pure Python 3 standard library, stdio JSON-RPC); they do **not** go into `~/.local/bin` and are not installed by `install.sh` — point the client config directly at `python3 <repo>/mcp/<name>/server.py`.

| server | Tools | Dependencies |
|---|---|---|
| `mcp/sdcard` | `sdcard_info`, `sdcard_scan`, `sdcard_put`, `sdcard_rm` | `bin/sdcard-scan`, `bin/sdcard-put`, `bin/sdcard-rm` |

Registration (one line per machine; paths are local): opencode writes `mcp.sdcard` in `~/.config/opencode/opencode.json`; Claude Code uses `claude mcp add --scope user sdcard -- python3 <server.py>` (stored in `~/.claude.json`); DSH writes `mcp-sdcard` in `~/.dsh/profiles/web/cordis.patch.yml`.

## Installation

```sh
git clone https://github.com/SQL0106/agent-tools.git ~/agent-tools
cd ~/agent-tools
./install.sh            # install bin/* as symlinks into ~/.local/bin
./install.sh --agent    # additionally install and enable the systemd user unit ssh-agent.service
```

- Installation uses **symlinks**: `~/.local/bin/<tool> -> <repo>/bin/<tool>`. Edit tools in this repo and changes take effect immediately.
- Pre-existing files with the same name (regular files or links pointing elsewhere) are first moved to `~/.local/bin/.bak-agent-tools-<YYYYMMDD>/`, then the link is created.
- `skills/session-search` is likewise symlinked to `~/.config/opencode/skills/session-search` (an old directory of the same name is backed up to `~/.config/opencode/skills/.bak-agent-tools-<YYYYMMDD>/`).
- Idempotent: re-running only reports "consistent" and touches no files.
- `rules/shared/` is the **shared rules layer** (`AGENTS.md` + 9 `agents-docs/*.md` files), installed by `./install.sh --rules` as symlinks under `~/.config/opencode/`. Syncing = `git pull` + `--rules --check`; the machine-local layer (`~/AGENTS.md`, `~/agents-docs/`) is never touched by it.

```sh
./install.sh --dry-run   # print what would be done only
./install.sh --check     # check consistency only (exit 0 if consistent, exit 1 on drift)
```

Verification:

```sh
for t in rsh rshc wsh sess ssh-unlock sudo-run session-search och mcpctl oc-update dsh-update oc-pair dsh-pair net-verify sync-obsidian; do
    command -v "$t" && readlink "$HOME/.local/bin/$t"
done
```

Installing on another Linux host/container: clone, run `./install.sh`, and make sure `~/.local/bin` is on `PATH`.

## SSH part (quick overview)

Target selection follows three hard rules:

| Scenario | Use |
|---|---|
| Linux / Android | `rsh host '<cmd>'`; to keep state or run several commands in a row → `rsh --sess host '<cmd>'` |
| Windows | `wsh host '<pwsh>'` (sess by default; only `--direct` uses one-shot ssh) |
| Entering a droidspaces container | Container runs sshd → connect to its dedicated alias; otherwise → `rshc host '<cmd>'` (legacy/compat wrapper) |

- The command is base64-encoded locally and decoded remotely, so quotes/newlines/CJK need zero escaping; the remote side always lands in `bash --noprofile --norc`.
- Commands involving `git`/`ssh`/`scp`/`rsync` automatically check and heal the remote ssh-agent; the local agent is idempotently unlocked by `ssh-unlock`.
- There is essentially one reason sess gets slow: a stale keeper → rebuild with `sess stop <host>`; **do not fall back to bare ssh**.
- On Windows, never "write a .ps1 then run `powershell -File`" (it pops up a window); use `wsh -f host -` or `-f host ./x.ps1`.

Full options, container mapping, performance numbers, known limitations, troubleshooting: **[docs/ssh.md](docs/ssh.md)**.

## Development conventions

See [AGENTS.md](AGENTS.md). Key points: edit tools in this repo (never `~/.local/bin` directly), `install.sh` installs symlinks, and docs/examples stay sanitized (no real hostnames/IPs/usernames/passphrases).

## License

Personal tools, WTFPL.
