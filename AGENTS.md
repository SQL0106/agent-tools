# AGENTS.md — agent-tools repository conventions

> This repository is the single source of truth for self-written agent tools. Upper-level rules live in `~/.config/opencode/AGENTS.md`,
> SSH usage details in [`docs/ssh.md`](docs/ssh.md), SSH implementation pitfalls and maintenance notes in
> [`docs/ssh-internals.md`](docs/ssh-internals.md).

## Layout

```
bin/          all executable entry points (single-file, no third-party dependencies)
skills/       opencode/Claude skill sources (session-search)
systemd/      user unit
docs/         tool details and known pitfalls
tests/        smoke tests
install.sh    symlink installation + optional ssh-agent unit
```

## Hard conventions

1. **Edit tools in this repo, never directly in `~/.local/bin`.** Installation uses symlinks:
   `~/.local/bin/<tool> -> <repo>/bin/<tool>`. Edits made in `~/.local/bin` are overwritten by the next
   `./install.sh` run and lose version history.
2. **Adding a tool**: put it in `bin/`, keep it a single file depending only on POSIX sh / bash / Python 3 standard library;
   mode 755 with an explicit shebang on the first line. If shared code is truly needed, create `lib/` and load it from the entry point via a
   repo-relative path — never rely on out-of-repo paths such as `~/.local/lib`.
3. **Install/uninstall only through `install.sh`**: pre-existing files with the same name are backed up to
   `~/.local/bin/.bak-agent-tools-<YYYYMMDD>/`; that directory, `*.bak-*` and `.agent/`
   never enter the repository. Use `--dry-run` to preview and `--check` to verify consistency.
4. **Sanitization is mandatory**: docs, comments and examples must not contain real hostnames, IPs, usernames, key path contents,
   or passphrases. Examples uniformly use `linux-host` / `android-host` / `ctr-host` / `win-host`.
   Local paths in code always use `$HOME` / `os.path.expanduser("~")`, never a hard-coded `/home/<user>`.
5. **Passphrases are never written to disk, printed, or put in argv**: the existing constraints of `sudo-run` and `ssh-unlock` must not be relaxed
   (see `docs/sudo-run.md` and `docs/ssh.md#ssh-unlock`).
6. **Read-only first**: query tools (`session-search`, `och`) always open the opencode DB with
   `mode=ro` and never write.
7. **Before committing**: `bash -n` / `sh -n` / `python3 -m py_compile` must all pass, then run
   `tests/smoke.sh`; `git status` must not show `.bak-*`, `__pycache__` or `.agent/`.

## Tool ownership

| Directory / file | Description |
|---|---|
| `bin/rsh` `bin/rshc` `bin/wsh` `bin/sess` `bin/ssh-unlock` | SSH / remote execution; details and pitfalls in docs/ssh.md, docs/ssh-internals.md |
| `bin/sudo-run` | Privileged command entry point, see docs/sudo-run.md |
| `bin/session-search` + `skills/session-search` | Read-only opencode session search, see docs/session-search.md |
| `bin/och` | Legacy v1 database queries; use session-search for new databases |
| `bin/mcpctl` | Claude Code MCP toggle |
| `bin/oc-update` `bin/oc-pair` | opencode core update / server pairing; `oc-pair` details in docs/oc-pair.md |
| `bin/dsh-pair` | DeepSeek Harness WebUI pairing (systemd user unit + relay), details in docs/dsh-pair.md |
| `bin/net-verify` | Local network self-check (TUN/mihomo/DNS/mirror), see docs/net-verify.md; `--timers` installs timers |
| `bin/archive-scan-compress` | In-place compression of self-scanned archive images (jpg/png → AVIF) and image-only PDFs; dry-run by default, `--apply` modifies files, see `--help` |
| `bin/sync-obsidian` | Obsidian vault Git sync (`--status`/`--dry-run`/`--json`), see docs/sync-obsidian.md; tests in `tests/sync-obsidian.sh` |
| `rules/shared/` | Shared rules layer (same git source on all three machines); `./install.sh --rules` installs symlinks, `--rules --check` verifies |

`androidctl`, `apkcap` and `capdb` remain separate repositories and are not merged here; third-party tools are not bundled either.

## Most common SSH pitfalls (must-read before changing protocol/implementation)

- **sess gets slow = stale keeper** (tens of seconds per command): rebuild with `sess stop <host>`; do not fall back to bare ssh.
- **`exit` kills the persistent shell** (rc=255); it is rebuilt automatically next time. This is expected behavior.
- **Nested `powershell`/`cmd` exit codes on Windows get swallowed into 1**: never hand-write
  `ssh win 'powershell ...'`, use only `wsh`.
- **Remote agent dead but socket still present** → `Permission denied (publickey)`; `rsh` fixes this automatically when
  the command involves `git`/`ssh`/`scp`/`rsync`; when disabled, fix it manually
  `rm -f ~/.ssh/agent.sock && systemctl --user restart ssh-agent && ssh-unlock`.
- **Container mapping only applies when entering a container**: bare `rsh host` always lands on the host shell; prefer giving the container sshd its own dedicated alias.
- **`rsh -s` accepts only a single command** (compound commands exit 2): use `rsh -f` instead.

For the full list (protocol framing, cache poisoning, container probing, droidspaces details) see
[docs/ssh-internals.md](docs/ssh-internals.md).