# HANDOFF — sudo-run fix

- Package: `sudo-run-fix` (new package, 2026-12-31; follows sealed audit package `HANDOFF-sudo-run-audit.md`)
- Status: **F1–F10 fixed, tests + docs updated, verification green, NOT committed** (per package instruction)
- Files changed in this package:
  - `bin/sudo-run`
  - `tests/sudo-run.sh` (new, mode 755)
  - `tests/smoke.sh` (minimal addition: invokes `tests/sudo-run.sh`)
  - `docs/sudo-run.md`
  - `rules/shared/agents-docs/security.md`
- Unrelated files (`bin/dsh-update`, `README.md`, `rules/shared/agents-docs/dsh.md`, `tests/dsh-update.sh`) were not touched; they were committed by the main session as `4a66baf`/`bc511c4` while this package ran.

## 1. Fix status by finding

| # | Status | What changed |
|---|---|---|
| F1 | fixed | `run_cmd` captures the password first and runs `unset SUDO_PASS` before `sudo` in all three branches (askpass, password, `-n`). Verified stub sees `ENV_SUDO_PASS=absent` in S and A branches, secret never in log/stdout. |
| F2 | fixed | Password branch now `exec sudo -S -p '' -- "$@" < <(printf '%s\n' "$pass")` (process substitution, no shell pipeline; `pipefail` no longer distorts rc). Verified with 100k-char secret + stub closing stdin early: rc=42 (not 141). |
| F3 | fixed | Every branch uses `exec`; wrapper PID == sudo PID, rc/signals belong to sudo. Verified stub logs `PID=$$` equal to backgrounded wrapper PID; rc=42 passes through. |
| F4 | fixed | New `askpass_usable()` requires `[ -f ] && [ -x ]`; directory/non-executable askpass ignored and falls back to structured source. Tests cover dir + non-exec. |
| F5 | fixed | After option loop, `--check` with extra operands prints `--check takes no command` + usage and exits 2 before any diagnostics/sudo call (stub log empty). Usage line updated. |
| F6 | fixed | `read_pass_file` and `source_state` distinguish `-L` (symlink, rejected), `! -e` (does not exist), `! -f` (not a regular file, rejected), `! -r` (exists, not readable, mode X). Verified missing vs mode 000 vs symlink vs dir. |
| F7 | fixed | Non-regular files rejected before open/read (`-L`/`! -f`); FIFO at fixed path no longer blocks (`timeout 2` returns normally in both `--check` and run, falls back to `-n`). |
| F8 | fixed (keep 512) | 512-char first-line limit retained and documented in `bin/sudo-run` usage/header, `docs/sudo-run.md`, `security.md`; 512 accepted, 513 rejected with reason and no value printed. Regular/non-symlink/single-line rules documented too. |
| F9 | fixed (documented) | `docs/sudo-run.md` and `security.md` state password source consumes stdin for `sudo -S` (command stdin empty); use executable `SUDO_ASKPASS` for caller stdin. Tests verify S branch yields empty `cat`, A branch yields caller data. |
| F10 | fixed | `source_state` adds `SUDO_ASKPASS` line: not set / executable regular file (preferred) / set but not an executable regular file (ignored). Verified askpass-preferred and askpass-ignored cases. |

Notes:
- `--check` still never prints any password value; structured lines only.
- In normal run mode `read_pass` stderr reasons remain suppressed (existing behavior, unchanged); reasons are shown in `--check` on stderr (same stream as diagnostics).

## 2. Tests / verification evidence

All commands run in `~/agent-tools` as local user; fixture HOME + stub `sudo` only; fake fixture secret (`FAKE_SECRET_*`) only in test temp dir removed by `trap`. No real password file content was read or printed.

1. Syntax:
   - `bash -n bin/sudo-run` → rc 0
   - `bash -n tests/sudo-run.sh` → rc 0
   - `sh -n tests/smoke.sh` → rc 0
2. `bash tests/sudo-run.sh` → **35 checks ok, RC=0** (covers F1–F10 + regressions: help/usage, env unset S/A, pipefail rc, exec PID, askpass dir/non-exec, missing/mode000/symlink/FIFO/dir rejection, 512/513, trailing blank, second-line content, empty first line, mode 644/400, fixed path, stdin caveat S/A, --check askpass/ignored/fail, arg pass-through, `--`, rc 3/100 single attempt, no temp files).
3. Sanity: same suite against old `git show HEAD:bin/sudo-run` (pre-fix) → **15 FAILs**, confirming tests detect F1–F10 regressions.
4. `bash tests/smoke.sh` → **SMOKE_RC=0**, `39 items, fail=0`, including:
   - `ok bash sudo-run`
   - `ok sudo-run --check (rc=0)`
   - `ok sudo-run does not print the password value`
   - `ok sudo-run regression (env/askpass/file/exec/check)`
5. Real-environment read-only `sudo-run --check` (no secret printed):
   ```
   SUDO_PASS            : not set
   SUDO_ASKPASS         : not set
   pass file            : /home/SQL916/.config/opencode/sudo.pass (exists, mode 600)
   pass source          : usable (value not printed to stdout)
   privilege test       : ok (uid=0)
   CHECK_RC=0
   ```
   `~/.local/bin/sudo-run` is a symlink to `~/agent-tools/bin/sudo-run`, so the fix is already effective.

## 3. Unresolved / residual

- No blocking items. Residual TOCTOU on stat→read of the fixed file path remains as noted in audit §2 residual (same-UID threat only; not in scope).
- `rules/shared/AGENTS.md` untouched (its "0600" wording remains a valid subset).
- No commit/push performed; main session to review and commit per instructions.

## 4. Next steps

1. Main session review `git diff` for `bin/sudo-run`, `docs/sudo-run.md`, `rules/shared/agents-docs/security.md`, `tests/smoke.sh`, new `tests/sudo-run.sh`.
2. Commit/push (note: shared-rules layer push follows repo workflow; `security.md` changed).
3. If desired, sync rules via existing `./install.sh --rules` (symlink already points at repo file, content updates live).