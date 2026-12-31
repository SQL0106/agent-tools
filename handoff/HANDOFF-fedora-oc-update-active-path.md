# HANDOFF — fedora oc-update hold active-path misresolution

- Package: `oc-update-active-path` (2026-12-31)
- Status: complete — root cause identified, `bin/oc-update` fixed + regression tests added, Fedora broken opencode restored to 2.5.1, Fedora interactive zsh verified, commits pushed.
- Follow-up to: `HANDOFF-fedora-npm-hold-fix.md` / `HANDOFF-fedora-interrupted-cleanup.md`.

## Root Cause

The failing message was:

```
!!! Cannot determine the active opencode version (/home/SQL916/.opencode/bin/opencode); not holding
```

Two things combined on Fedora:

1. **`/usr/local/bin/opencode` was actually missing and the npm global package was broken.**
   - `/usr/local/lib/node_modules/@opencode/cli` had been overwritten with `@opencode/cli@2.7.0`, where `bin/opencode.exe` was only the 229-byte postinstall-error stub (mtime 21:25, interrupted npm update), and `/usr/local/bin/opencode` did not exist (npm temp symlinks `.opencode-8qOgnMKv` / `.opencode2-bIZarCkn` remained).
   - An intact `@opencode/cli@2.5.1` package tree existed at `/usr/local/lib/node_modules/@opencode/.cli-wLFX4KAE` (full 274 MB binary, reports `opencode v2.5.1`).
   - This was the broken state left by the earlier interrupted `sudo npm update` path from the old `upgrade` alias, not a clean Fedora install at test time.
2. **`bin/oc-update`'s active resolver fell back to a nonexistent target.**
   - `active_bin()` (old lines 116-124) ran `type -P opencode`; with no executable on PATH it returned empty, then unconditionally printed `$BIN`.
   - `BIN` selection (old lines 108-114) was: `OC_BIN` unset; `[ -e "$HOME/.opencode/bin/opencode" ]` false; `[ ! -e /usr/local/bin/opencode ]` true because `/usr/local/bin/opencode` was missing → `BIN="$HOME/.opencode/bin/opencode"` (nonexistent).
   - `ver_of` therefore failed, and `cmd_hold` printed that nonexistent path as "the active opencode version". It never tried `PATH` candidates with a parsable version, nor the npm global bin (`/usr/local/lib/node_modules/@opencode/cli/bin/opencode.exe`), and treated a non-executable `~/.opencode/bin/opencode` as a valid fallback.

Interactive Fedora shells also define `alias opencode='SHELL=/bin/bash opencode'` in both `~/.zshrc` and `~/.bashrc`, so `oc-update --help` wording and active lookup must not depend on shell alias resolution; the script's own manual PATH scan handles this.

## Changed Files

### `bin/oc-update`

- Added `is_exec_file()` (`-f` and `-x`) and `path_opencode()` (manual PATH scan in PATH order; independent of shell aliases/functions).
- Rewrote `active_bin()`:
  - uses `OC_BIN` only when it is an existing executable file;
  - otherwise returns the first executable `opencode` on `PATH` whose version parses via `ver_of`/`is_version`;
  - if PATH has executables but none parses, returns the first executable so the error names the actual path;
  - only if nothing executable is on PATH, falls back to existing executable install targets (`$BIN`, `$NPM_GLOBAL_DIR/bin/opencode.exe`, `$HOME/.opencode/bin/opencode`);
  - returns 1 when no executable exists at all (never returns a nonexistent/non-executable `~/.opencode/bin/opencode`).
- Install-target `BIN` selection now requires `$HOME/.opencode/bin/opencode` to be executable (`-x`) for the standalone branch.
- `oc_paths()` uses `path_opencode()`.
- `cmd_hold` and `update_main` handle an empty active result with accurate messages (`no executable opencode found on PATH or at $BIN`), skip plugin invocations safely when empty, and guard the post-update version check.
- `--help` documents `OC_BIN` as overriding active selection + install target, ignored unless executable.

### `tests/oc-update.sh`

- Isolated per-case `HOME` and added `NO_OC_BIN`/`TEST_PATH_EXTRA`/`TEST_PATH_ONLY` helpers for tests without `OC_BIN`.
- Added 5 regressions (now 24 total, all `ok`):
  - PATH opencode resolves when `~/.opencode/bin/opencode` is absent and writes hold (no `Cannot determine`).
  - non-executable `~/.opencode/bin/opencode` and non-executable PATH entries are skipped; hold records PATH version 2.5.1.
  - npm layout resolves active via PATH without `OC_BIN`, records 2.5.1; held run skips curl/npm and keeps v2.5.1.
  - no executable anywhere: rc 1, no hold written, accurate "no executable opencode found" message.
- Existing npm layout hold/held-unhold/sudo tests still pass.

### `README.md`

- Documented PATH-first active resolution and that `OC_BIN` only overrides when executable.

### Fedora host repair (not in git)

- Moved broken `@opencode/cli` (2.7.0 postinstall stub) out of the global node_modules to `/usr/local/lib/opencode-cli.broken-2.7.0-20261231-2125` (kept as rollback backup).
- Moved intact existing `/usr/local/lib/node_modules/@opencode/.cli-wLFX4KAE` (v2.5.1, full working binary) to `/usr/local/lib/node_modules/@opencode/cli`.
- Recreated `/usr/local/bin/opencode -> ../lib/node_modules/@opencode/cli/bin/opencode.exe`.
- No npm/network/binary update was run. After repair: `opencode v2.5.1`, `npm ls -g --depth=0` → `@opencode/cli@2.5.1`.
- Stale npm temp symlinks `/usr/local/bin/.opencode-8qOgnMKv` and `/usr/local/bin/.opencode2-bIZarCkn` were left untouched (they do not affect the `opencode` name; report only).
- Old stale script copy found: `/home/SQL916/.local/bin/oc-update.sh` (Nov 11 old Chinese version, old `sudo npm i -g` logic). It is not named `oc-update`, not referenced by rc files or crontab, and not on PATH as `oc-update`; left untouched and reported only.

## Verification Evidence

Local (realme container):

- `bash -n bin/oc-update` and `bash -n tests/oc-update.sh` → pass.
- `bash tests/oc-update.sh` → 24/24 `ok`, rc 0.
- `bash tests/smoke.sh` → `39 items, fail=0`, plus all tool regressions pass (including `oc-update regression`).
- Commit `c88adf4` pushed to `origin/master`.
- Fedora `~/agent-tools` fast-forwarded to `c88adf4`; untracked `bin/archive-scan-compress` preserved (still `??`).

Fedora verification:

- `zsh -lic 'oc-update --help'` → new English help, including:
  `OC_BIN                    Override the opencode binary (active selection and`
  `install target; ignored unless executable)`.
- `zsh -lic 'oc-update hold; echo rc=$?'` → `Already holding opencode 2.5.1 (hold file: /home/SQL916/.agent-oc/hold)`, rc 0; no `Cannot determine`.
- Controlled held `oc-update` run in interactive zsh with logging stubs (`curl`, `npm`, `sudo`, `python3`) + opencode wrapper delegating `--version` to real `/usr/local/bin/opencode`:
  - `Active opencode: 2.5.1 (.../opencode)`
  - `Binary update skipped: held at opencode 2.5.1`
  - calls log: only `opencode plugin update`, `python3 .../patch-supermemory-timeout.py`, `opencode plugin check`
  - no `curl`/`npm`/`sudo` calls; hold file unchanged (mtime 21:16, content `2.5.1`); real `opencode --version` → `opencode v2.5.1`.
- `bash tests/oc-update.sh` on Fedora → 24/24 `ok`, rc 0.
- `type -a oc-update` in zsh and bash → `/home/SQL916/.local/bin/oc-update` → `readlink -f` → `/home/SQL916/agent-tools/bin/oc-update` (symlink, live repo file).
- Fresh login shell `alias upgrade` in zsh/bash shows no `sudo npm update`.

## Commit and Push

- Code commit: `c88adf4` (`oc-update: resolve active binary from PATH and ignore non-executable candidates`), pushed `c5b9e36..c88adf4 master -> master`.
- Handoff commit: pushed after `c88adf4`; Fedora `~/agent-tools` pulled to include it as well.

## Unresolved / Notes

- Any interactive shell opened before the 21:16 rc-file fix still holds the old `upgrade` alias with `sudo npm update` in memory; user should open a new shell (or re-source rc) before running `upgrade`. New shells are already clean.
- No `oc-update` path-hash/cache issue: `~/.local/bin/oc-update` is a symlink to the repo file, so scripts read the new content every run.
- Old `/home/SQL916/.local/bin/oc-update.sh` remains as a stale unrelated file; not invoked by `oc-update` or rc/cron, left untouched.
- Broken 2.7.0 backup at `/usr/local/lib/opencode-cli.broken-2.7.0-20261231-2125` and rc backups on Fedora remain for rollback; can be deleted later if desired.
- Fedora rc files/aliases already fixed in prior package; no rc changes made here.