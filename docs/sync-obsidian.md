# sync-obsidian

`sync-obsidian` syncs an Obsidian vault Git repository from the container: it stages all changes,
commits them when something changed, fetches and integrates remote work (rebase by default), and
pushes. It is designed for the phone vault shared with the container, where the checkout is owned
by the Android uid and the repository's `origin` is an SSH URL that does not work inside the
container.

## Modes and options

| Command | Behaviour |
|---|---|
| `sync-obsidian` | Stage, commit when changed, fetch, integrate (rebase), push |
| `sync-obsidian --status` | Local state only; no network access and no writes |
| `sync-obsidian --dry-run` | Read-only remote check plus the plan; writes nothing |
| `sync-obsidian --no-push` | Commit and integrate, skip push |
| `sync-obsidian --strategy merge` | Merge remote commits instead of rebasing |

Other options: `--vault PATH`, `--branch NAME`, `--remote NAME`, `--remote-url URL` (one-run
override, repository config unchanged), `-m/--message TEXT`, `--json` (single JSON result object
on stdout), `-v/--verbose` (Git commands on stderr, URLs redacted).

Defaults: vault `/storage/emulated/0/Documents/Composition`, branch `main`, remote `origin`,
strategy `rebase`. Environment overrides: `OBSIDIAN_VAULT_DIR`, `OBSIDIAN_SYNC_BRANCH`,
`OBSIDIAN_SYNC_REMOTE`.

Exit codes: `0` synced / up to date / status or dry-run completed; `1` unexpected Git or system
error; `2` invalid usage; `3` merge/rebase conflict (aborted, local commits kept); `4` another
sync is already running; `5` network or authentication error; `6` repository problem (missing
vault, not a Git repo, detached HEAD, wrong branch, unfinished operation, missing remote).

## Design

- **No global Git config or remote URL rewrites.** Git runs with a per-command
  `-c safe.directory=<vault>` and `-c core.quotepath=false`, so no global `safe.directory` entries
  accumulate, and the remote URL in `.git/config` is never changed (`--remote-url` is a one-run
  override only). After a successful push where the branch has no upstream or its upstream does
  not match `<remote>/<branch>`, the tool sets `branch.<branch>.remote` and
  `branch.<branch>.merge` in `.git/config` (equivalent to `git push -u`); otherwise
  `.git/config` is left byte-identical.
- **Authentication without tokens on disk.** For a GitHub SSH remote (`git@github.com:owner/repo`
  or `ssh://git@github.com/...`), the effective URL is derived as `https://github.com/owner/repo.git`
  for that run only. Fetch, ls-remote, and push receive the explicit URL; the credential helper
  `!gh auth git-credential` is injected with `-c` (only when `gh` is on `PATH`). No token is read,
  printed, or stored by the tool, and `origin` stays untouched in `.git/config`.
- **Safe integration.** Local changes are committed first (when present). Pushes to an existing
  remote branch use `git fetch <url> +refs/heads/<branch>:refs/remotes/<remote>/<branch>`, then
  integrate by `rebase` (default) or `merge`/fast-forward. A conflict aborts the operation
  (`rebase --abort` / `merge --abort`), lists the conflicting files, prints a ready-to-run pull
  command, and exits `3`; the repository is left with no in-progress state and local commits
  intact. A non-fast-forward push rejection (remote advanced concurrently) triggers one re-fetch,
  re-integrate, and push retry.
- **Concurrency.** An exclusive `flock` keyed by the canonical vault path under
  `${XDG_CACHE_HOME:-~/.cache}/sync-obsidian/` prevents overlapping runs; a second run exits `4`
  and reports the holder PID. `--status` and `--dry-run` do not take the lock (status reports it).
- **Preflight.** Detached HEAD, branch mismatch, unfinished merge/rebase/cherry-pick/revert/bisect,
  missing repository root/commits, and missing remote fail early with exit `6` and an actionable
  message. Read-only commands run with `GIT_OPTIONAL_LOCKS=0` so `--status` and `--dry-run` do not
  refresh the index; all Git calls use `GIT_TERMINAL_PROMPT=0` and `LC_ALL=C` for deterministic
  errors. GitHub auth failures and network failures are classified into clear messages and exit `5`.
- **Machine-readable results.** `--json` prints one object with `ok`, `mode`, `exit_code`, `vault`,
  `branch`, `head`, `remote`, `worktree`, `tracking`, and mode-specific blocks (`plan`, or
  `committed`/`fetch`/`integration`/`pushed`). Errors include `error.kind`, `error.message`, and
  where relevant `error.files`, `error.hint`, or `error.details` (credentials redacted).
- **Network.** Git inherits the caller's proxy environment; direct HTTPS worked in the container,
  but if a non-interactive run stalls on GitHub, export `http_proxy`/`https_proxy`
  (`http://127.0.0.1:7890`) and `all_proxy` (`socks5://127.0.0.1:7890`) explicitly before calling
  `sync-obsidian` (non-interactive shells do not read profile files). Network Git calls have no
  built-in timeout, so a stalled connection can hang while holding the sync lock; wrap the command
  in an outer `timeout` or make sure the proxy is exported when running non-interactively.

## Tests

`tests/sync-obsidian.sh` is self-contained: it creates temporary repositories and a bare remote
under `${TMPDIR:-/tmp}` (override with `SYNC_OBSIDIAN_TEST_DIR`), sets `GIT_CONFIG_GLOBAL` to an
empty file, and isolates the lock cache via `XDG_CACHE_HOME`. It covers status/no-op, commit+pull+push, default commit message, first push
to an empty remote, unpushed commits, rebase and merge integration, rebase/merge conflict abort
(including JSON), `--no-push`, dry-run side effects and plan (clean, dirty, remote ahead),
preflight errors (detached/wrong branch/non-repo/missing/no remote/unfinished op), lock
concurrency, concurrent remote advance retry, `--remote-url` config isolation, auth/network
classification, and usage errors. It never touches the real vault or a real remote.