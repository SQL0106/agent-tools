# HANDOFF — sudo-run audit

- Package: `sudo-run-audit` (new package, 2026-12-31)
- Status: **audit complete — fixes NOT applied** (per user: audit first, dispatch a separate subagent to fix)
- Scope: read-only review + fake-`$HOME`/stub-`sudo` verification. No real `sudo.pass` content was read, printed, or stored.

## 1. File-change state

- Product files (`bin/sudo-run`, `docs/sudo-run.md`, `tests/*`, `rules/shared/agents-docs/security.md`): **unchanged** by this audit.
  - An earlier in-package attempt edited `bin/sudo-run`; it was fully reverted with `git -C ~/agent-tools checkout -- bin/sudo-run`. `git status` shows no change to `bin/sudo-run` or any other sudo-run-related file.
  - `git status` currently shows ` M bin/dsh-update`, which was already/independently modified and is **not touched by this audit**.
- New file: this handoff only.
- Temporary probes lived in `/tmp/opencode/sr-audit.*` and were removed (`mktemp -d` + `trap rm -rf`; probe script removed after run).

## 2. Findings (all against original `bin/sudo-run`, line numbers from `nl -ba`)

Severity scale: High = security/secret leak or wrong result in normal use; Medium = correctness/security hardening or bypass of intended source; Low = diagnostics/UX/doc mismatch.

| # | Sev | Location | Issue / trigger | Evidence | Suggested fix |
|---|---|---|---|---|---|
| F1 | Medium | `bin/sudo-run:72-84` | `SUDO_PASS` from the environment is **never unset** before `sudo` runs, in all three branches (`sudo -A`, `sudo -S` pipeline, `sudo -n`). The secret value enters the `sudo` process environment (and any child if sudoers does not `env_reset`, or an askpass helper inspects env). | Stub `sudo` logging `[ "${SUDO_PASS+set}" ]`: with `SUDO_PASS=$TEST_SECRET` and `sudo-run true` → `MODE=S`, `ENV_SUDO_PASS=present`; with executable `SUDO_ASKPASS` + env secret → `MODE=-A`, `ENV_SUDO_PASS=present`. Secret itself absent from argv/log/output (`log_has_secret=no`). | Capture env value first (e.g. `pass=$(read_pass ...)`), then `unset SUDO_PASS` before every `sudo` invocation (askpass branch too). |
| F2 | Medium | `bin/sudo-run:16,78-81` | `set -o pipefail` is active and `printf '%s\n' "$pass" \| sudo -S ...; rc=$?` takes the **pipeline** status. If `sudo` exits before/while reading stdin (NOPASSWD with `-S`, fast sudo error, SIGPIPE), `printf` can fail with SIGPIPE and the script returns 141 instead of sudo's rc. Latent race: 10× stub that ignores stdin returned 42 every time, but pipefail pipeline semantics are deterministic: `bash -c 'set -o pipefail; { sleep 0.1; printf x; } \| true; echo rc=$?'` → `rc=141`. | See above. | Replace wrapper pipeline with `exec sudo -S -p '' -- "$@" < <(printf '%s\n' "$pass")` (pipe via process substitution, no shell wrapper), or at minimum `rc=${PIPESTATUS[1]}`. |
| F3 | Medium | `bin/sudo-run:73-84` | No `exec`: the shell remains as parent of `sudo`. Killing `sudo-run` directly (SIGTERM) kills only the wrapper; `sudo`/the target command keeps running orphaned while caller already received rc 143. Also contradicts "your command is executed once" expectations on cancellation. | Stub sleeps 1s: `wrapper_pid=29213 stub_pid=29217 same_pid=no wrapper_rc_after_term=143 stub_alive_after_wrapper_death=yes`. | `exec sudo ...` in every branch (use `< <(printf ...)` for the password branch). Then wrapper PID == sudo PID, exit code and terminal signals belong to sudo. |
| F4 | Medium | `bin/sudo-run:72` | Askpass usability checks only `[ -x "$SUDO_ASKPASS" ]`. A **directory** is `-x`; `sudo-run` then always chooses `sudo -A`, `sudo` cannot exec the directory, and the valid structured password source is never tried (no fallback). | Stub run with `SUDO_ASKPASS=$ROOT/askdir` (chmod 700 dir) + `SUDO_PASS` set → `rc_dir_askpass=0`, logged `MODE=A` (stub accepts -A; real sudo would fail and rc≠0, hiding the valid SUDO_PASS). | Require a regular executable file: `[ -f "${SUDO_ASKPASS}" ] && [ -x "${SUDO_ASKPASS}" ]`; document "executable regular file". Non-executable file already falls back correctly (verified `MODE=S`). |
| F5 | Low | `bin/sudo-run:107-126` | `--check` silently ignores extra operands: `sudo-run --check bogus` exits 0 and runs only diagnostics; caller/agent could misread "ok" as command execution or fail to notice a typo'd invocation. | Real run: `~/agent-tools/bin/sudo-run --check bogus` → `rc=0`, no usage error, only diagnostics printed. Stub run: `--check bogus` → `rc=0 has_usage=no`, only 1 `id -u` call. | After option loop, if `check_mode=1` and `$# -gt 0`, print error + usage and `exit 2`. |
| F6 | Low | `bin/sudo-run:40,94-99` | `--check` / error text inaccurately classify the pass file: existence tested with `[ -r ]`, so an existing but unreadable file (mode 000) is reported `(missing)`; a missing file emits misleading `no source: ... is not readable`. A symlink is reported only as "mode 777, expected 600 or 400". | Fake `$HOME` mode-000 file: `--check` prints `pass file ... (missing)` while `file_exists=yes`, plus `no source: ... is not readable`. Missing-file fake `$HOME`: prints `pass file ... (missing)` and stderr `no source: ... is not readable`. Symlink to valid 600 target: `(exists, mode 777)` then `mode of ... is 777, expected 600 or 400`. | Distinguish with `-L` (symlink rejected), `! -e` ("does not exist"), `! -f` ("not a regular file"), `! -r` ("not readable"); same distinctions in `source_state` (`symlink, rejected` / `exists, not readable, mode X` / `not a regular file, rejected`). |
| F7 | Medium/Low | `bin/sudo-run:40-46` | Non-regular files are not rejected before reading. A FIFO at the fixed path with mode 600 passes `[ -r ]` and mode check, then `IFS= read -r line < "$f"` **blocks forever**. | Fake `$HOME` + `mkfifo sudo.pass; chmod 600`: `timeout 1 sudo-run --check` → `rc=124` (hung; killed by timeout). | Add `[ -f "$f" ]` (and `! -L`) checks before `stat`/`read`. |
| F8 | Low | `bin/sudo-run:49` vs `docs/sudo-run.md:27-30`, `rules/shared/agents-docs/security.md:13` | Undocumented hidden constraint: first line >512 characters is rejected as "too long"; docs say only "one line holding only the value". Also symlink/non-regular rejection is undocumented. | Fake file with 513 `a` chars (mode 600): `--check` reason `is too long`, `source unavailable`; 512 chars accepted (`MODE=S`, `STDIN_LEN=512`). | Either document "regular file, not a symlink, non-empty first line ≤512 chars, rest blank/whitespace-only" in `docs/sudo-run.md` and `security.md`, or drop the arbitrary 512 limit. Keep code/docs aligned. |
| F9 | Low | `bin/sudo-run:78` vs `docs/sudo-run.md`, `security.md` | Documented behavior gap: with a password source, the command's stdin is the `sudo -S` pipe (EOF after password), so caller stdin is not forwarded. Works normally with askpass (`sudo -A` keeps caller stdin). Users piping data into `sudo-run` silently get empty input. | Stub reads one password line then `exec cat`, invoked as `printf 'caller-data\n' \| sudo-run cat` → `rc=0`, `cat_out=<>`, `STDIN_LEN=<secret length>`. | Document explicitly: password source consumes stdin for sudo (`sudo -S`); for commands needing stdin use executable `SUDO_ASKPASS` (or a file inside the command). Do not "fix" by mixing caller stdin into the password pipe without verifying sudo's read-ahead behavior. |
| F10 | Low | `bin/sudo-run:88-105` | `--check` does not report `SUDO_ASKPASS` state even though it is the highest-priority path; diagnostics can say `pass source: unavailable` and then `privilege test: ok (uid=0)` via askpass with no explanation. | Fake `$HOME` no pass file, `SUDO_ASKPASS=<directory>`: `--check` output has `askpass_mentioned=no`, `pass source: unavailable`, `privilege test: ok (uid=0)`, `rc=0`. | Add a structured `SUDO_ASKPASS` line: not set / executable (preferred) / set but not an executable regular file (ignored); run askpass usability after F4 fix. |

Residual low-risk note (no action needed unless hardening): `read_pass_file` does stat → read on the fixed path without `O_NOFOLLOW`/fd pinning (TOCTOU if another same-UID process swaps the path between checks). Directory is user-owned `~/.config/opencode`; same-UID can read the file anyway.

## 3. Verified-normal checklist

All with fake `$HOME` and stub `sudo` (no real sudoers, no network, no real password file content accessed); real `--check` was run twice read-only (see item 7).

1. **Exit codes / no retry**: stub rc 3/100/42 → `3/100/42`, one `MODE=` log entry each (`attempts=1`); stub ignoring stdin + rc 42 → `rc=42`, `attempts=1` (F2 race only theoretical in these 10 runs).
2. **Argument pass-through**: `sudo-run echo 'a b' '' '--' '-n' '*.txt'` logged `ARG0=<echo> ARG1=<a b> ARG2=<> ARG3=<--> ARG4=<-n> ARG5=<*.txt>`, `POPT=<>`, `MODE=S`, rc 0. Front `sudo-run -- echo -n ''` logged `ARGC=3`, `ARG0=<echo> ARG1=<-n> ARG2=<>` (wrapper `--` correctly not passed twice).
3. **Secret never in argv/log/stdout**: all logs/`--check` outputs checked for fixture value → `log_has_secret=no`, `has_secret=no`; stdin length equals fixture length (`STDIN_LEN=16` for 16-char fixture); `printf` is a bash builtin so no argv exposure.
4. **File-mode/format rules**: 0600 & 0400 accepted (`MODE=S`, stdin len matches); 0644 rejected → fallback `MODE=n`; trailing blank/whitespace-only lines accepted (`MODE=S`); second line with content rejected → fallback `MODE=n`, error text does not leak content (`out_has_secret=no`); empty first line check present (code line 48); fixed path ignores `SUDO_PASS_FILE=<alt valid file>` (`MODE=n`, no alt read).
5. **No-source fallback**: no env/file → `MODE=n`, rc passthrough (7). Non-executable `SUDO_ASKPASS` file ignored → falls back to env `MODE=S`; regular executable `SUDO_ASKPASS` preferred → `MODE=-A`.
6. **`--check` rc semantics**: usable env source + stub uid 0 → `rc=0`, structured lines, no secret printed; invalid mode 644 + failing `id -u` stub rc 1 → `rc=1`, prints `privilege test : failed (rc=1; ...)` and reason without content. Extra-arg bug is F5.
7. **Real environment `--check`** (read-only, before revert; no content printed): `pass file ... (exists, mode 600)`, `pass source: usable`, `privilege test: ok (uid=0)`, `rc=0`. No real passphrase ever entered agent output.
8. **No temp files**: run with `TMPDIR=$WATCH`, valid env password, stub rc 0 → `watch_entries=0`; `printf` pipeline creates only a pipe.
9. **Wrapper basics**: `bash -n bin/sudo-run` → rc 0; `--help` rc 0; no args rc 2; unknown `-n` rc 2 (no such wrapper option; pass-through to command requires `--`).

## 4. Proposed patch shape (for the fixing subagent)

- `bin/sudo-run`:
  - `read_pass_file`: add `-L` / `! -e` / `! -f` / `! -r` ordered checks and distinct messages; keep mode 600/400, verbatim first line, ≤512, trailing-blank rule.
  - Add `askpass_usable()` requiring `-f` + `-x` regular executable file.
  - `run_cmd`: capture `pass`, `unset SUDO_PASS`, then **exec** every branch:
    - askpass: `exec sudo -A -- "$@"`
    - password: `exec sudo -S -p '' -- "$@" < <(printf '%s\n' "$pass")` (process substitution = pipe, no temp file, no wrapper PID, no pipefail distortion)
    - fallback: `exec sudo -n -- "$@"`
  - `source_state`: report `SUDO_ASKPASS` status; file state via `-L` / `! -e` / `! -f` / `! -r`; preserve "value never printed".
  - Option loop: reject extra operands when `check_mode=1` with usage + `exit 2`; update `--check` usage line to "takes no command".
- `tests/sudo-run.sh` (new, modeled on `tests/oc-update.sh`): fake `$HOME` + stub `sudo` logging mode/argv/stdin length/env presence; cases for every item in §3 plus F1 (`ENV_SUDO_PASS=absent`), F2 (rc under non-reading stub), F3 (exec: wrapper PID == sudo PID), F4 (askpass dir ignored → falls back), F5 (extra args rc 2), F6/F7 (missing/mode000/symlink/FIFO rejected without hanging, FIFO wrapped in `timeout`), F8 docs/limit, G/H/I/J regressions. No real password file; remove temp dir in `trap`.
- `tests/smoke.sh`: add a block invoking `tests/sudo-run.sh` (same pattern as `oc-pair.sh`/`oc-update.sh`).
- `docs/sudo-run.md`: document source priority (askpass → env → file → `sudo -n`), regular-file/non-symlink/≤512-char constraint, `--check` takes no command, env `SUDO_PASS` unset before sudo, stdin caveat under password source, exec/exit/signal pass-through.
- `rules/shared/agents-docs/security.md` (real file: `~/agent-tools/rules/shared/agents-docs/security.md`, symlinked from `~/.config/opencode/agents-docs/security.md`): update line 12-13 wording to match (askpass executable regular file; file regular/non-symlink/≤512; stdin caveat optional; `--check` no command).
- Keep `bin/sudo-run` mode 755; do not touch `rules/shared/AGENTS.md` (its "0600" is a subset, not wrong).

## 5. Open questions / next steps

1. Fixing subagent to apply F1–F10 (priority F1/F2/F3/F4/F7; docs F8/F9; diagnostics F5/F6/F10), add tests, run `bash -n`, `tests/sudo-run.sh`, `tests/smoke.sh`, then `git diff` review (do not commit here per package instruction).
2. Decide whether to keep the 512-char limit (recommend keep + document) or remove it.
3. Verify the fix's real-environment `sudo-run --check` (still read-only; never print content) after changes.
4. Confirm with main session before any commit/push.