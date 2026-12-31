# HANDOFF — dsh-update hold/unhold, design fixes, and regression tests

- Package: `dsh-update-hold` (new package, 2026-12-31)
- Status: complete — tests pass, implementation pushed to `origin/master`

## Goal

Per the user request after the `oc-update` hold/unhold work:

1. Add `hold` / `unhold` to `bin/dsh-update` while preserving all existing flags and the default update behavior.
2. Fix confirmed design issues: exit codes, `ver_of` validation, help/comment completeness, registry metadata validation, plugin/config validation failures, stale temp directory cleanup warnings, sudo handling, and `--check` read-only behavior.
3. Update `README.md`, `tests/smoke.sh`, and the dsh-update section of `rules/shared/agents-docs/dsh.md`.
4. Add `tests/dsh-update.sh` using only temporary `HOME`, temporary `DSH_PREFIX`, and PATH stubs (no real updates, network, or state changes).
5. Commit and push to `origin/master`, with all new/modified script output, help, comments, tests, README, and this handoff in standard English.

## Changed Files

- `bin/dsh-update`
  - Added `hold` / `unhold` subcommands. State file: `~/.dsh/update-hold`.
  - `hold` records the current active `dsh --version` idempotently and refuses (rc 1) when the active version is unrecognized.
  - `unhold` removes the hold file idempotently; on an unheld host it prints a notice and exits 0.
  - While held, registry lookup/curl and the DSH package upgrade are skipped; profile plugin updates (unless `--skip-plugins`), profile validation, and restart logic still run.
  - `--check` reports the held state and skipped upgrade without side effects (no install, stop/restart, plugin update/validation, or hold-file rewrite).
  - If the active version differs from the recorded hold, a warning is printed and the hold is updated to the active version (keeping the current version). Under `--check`, the mismatch is reported but the hold file is not modified.
  - Invalid hold files warn and are ignored (treated as not held).
  - `--force` does not bypass a hold; users must run `unhold` first.
  - Added full English `usage()`: Usage, Environment, State, Behavior, and Exit status. Unknown arguments, `--tag` missing/invalid values, and extra arguments print usage to stderr and exit 2.
  - Exit status is now consistent: 0 = success (including up to date, held, hold/unhold, help); 1 = update failure (registry lookup, npm install, version verification, hold-state write, plugin update, profile validation, service restart); 2 = invalid arguments. Failures no longer abort before profile validation/restart; a final summary returns 1 if any step failed.
  - `ver_of` reads the last field of the first non-empty `--version` line, strips a leading `v`, and validates the version shape.
  - Registry metadata parsing validates version shapes in `json_tag`/`json_has` and verifies the advertised dist-tag version exists in the registry's `versions` map; malformed/empty metadata is ignored.
  - `dsh plugin --profile <p> update` failures and `dsh --profile <p> --dump-config` failures are both counted in the exit status.
  - Stale `@deepseek-ai/.dsh-*` directory cleanup now runs after the sudo decision, retries with sudo when needed, and warns explicitly if removal still fails (warning-only unless npm also fails).
  - Unwritable prefix detection checks both `lib/node_modules` and `lib/node_modules/@deepseek-ai`; `run_root` gives a clear error if `sudo` is missing. `SUDO_PASS` is only passed via stdin and is never printed.
  - `--check` never stops/restarts services or writes state; a registry lookup failure under `--check` returns 1.
- `tests/dsh-update.sh` (new)
  - 39-pass regression suite using temporary `HOME`, temporary `DSH_PREFIX`, fake `dsh`/`curl`/`npm`/`sudo`/`systemctl`/`sleep` stubs, and no real network or state changes.
  - Covers: help/`-h`, invalid/extra/conflicting arguments with stderr usage and rc 2, `--check`/`-n` no-side-effect behavior, up-to-date path, update path with stop/restart, version verification, `--force`, `--tag next`, `--skip-plugins`, hold/unhold idempotency, held skip behavior, held `--check`, held `--force`, unhold resume, hold mismatch rewrite, hold mismatch under `--check`, invalid hold, unrecognized version rejection, npm failure, version mismatch, plugin failure, `--dump-config` failure, registry failure, invalid metadata version, `--check` registry failure, stale directory cleanup success/failure warning, sudo branch with stdin-only `SUDO_PASS`, missing sudo error, `--restart`, and restart failure.
- `tests/smoke.sh`
  - Added `dsh-update` to the `--help` list and added the `dsh-update` regression test block.
- `README.md`
  - Added the `dsh-update` tool overview row (with hold/unhold description) and added `dsh-update` to the verification command list.
- `rules/shared/agents-docs/dsh.md`
  - Updated the dsh-update bullet: corrected path to `~/.local/bin/dsh-update`, documented `hold`/`unhold` behavior, `--check` no-side-effect semantics, stale-cleanup warning, and exit codes.

## Key Design Tradeoffs

- **Hold state is version-based**: `~/.dsh/update-hold` stores the held version, so manual version switches are detected, warned about, and adopted as the new held version.
- **Held mode performs no registry/curl/npm calls at all**: it works offline and cannot accidentally update the DSH package; profile plugins and validation still run (unless `--skip-plugins`), and `--restart` still works.
- **Failure aggregation mirrors oc-update**: binary/npm/version/plugin/profile/restart failures set flags and return 1 at the end, after profile validation and necessary service restart have still run instead of exiting early.
- **Profile validation and restart failures return 1**: both are treated as update failures and documented in `--help`. Stale `.dsh-*` removal failure is a warning only unless npm itself fails, because a successful install can still be valid.
- **`--check` remains read-only**: registry lookup is allowed for reporting the plan, but no files, services, plugins, or hold state are modified; a registry lookup failure returns 1.
- **No new dependencies**: bash plus existing host tools only.

## Verification Evidence

Syntax checks:

- `bash -n bin/dsh-update` → ok
- `bash -n tests/dsh-update.sh` → ok
- `sh -n tests/smoke.sh` → ok
- `shellcheck` → not installed on this host

`./tests/dsh-update.sh` (rc=0, 39 passes):

```text
ok   help lists usage, flags, hold/unhold, state file, and exit status
ok   -h shows help
ok   invalid arguments (bogus): usage on stderr, rc 2
ok   invalid arguments (--tag): usage on stderr, rc 2
ok   invalid arguments (hold extra): usage on stderr, rc 2
ok   invalid arguments (unhold extra): usage on stderr, rc 2
ok   invalid arguments (--help extra): usage on stderr, rc 2
ok   invalid arguments (--check extra): usage on stderr, rc 2
ok   invalid arguments (--check hold): usage on stderr, rc 2
ok   --check reports planned update without install, stop/restart, or side effects
ok   -n reports up-to-date without installing or stopping service
ok   default up-to-date path updates plugins and validates profiles
ok   update installs verified version, stops/restarts dsh-web, updates plugins
ok   --force reinstalls the current version
ok   --tag selects requested dist-tag version
ok   --skip-plugins skips plugin update and still validates profiles
ok   hold records active version and is idempotent
ok   held update skips registry/npm and updates plugins/validates profiles
ok   held --check reports held and skipped upgrade with no side effects
ok   --force does not bypass hold
ok   unhold removes hold and is idempotent
ok   unhold resumes registry lookup and update
ok   hold mismatch warns, updates hold to active version, keeps current version
ok   hold mismatch under --check warns without modifying hold file
ok   invalid hold file warns and is ignored
ok   hold rejects an unrecognized active version with rc 1
ok   npm failure returns rc 1, still updates plugins and validates profiles
ok   version mismatch returns rc 1, still updates plugins and validates profiles
ok   plugin update failure returns rc 1, profile validation still runs
ok   --dump-config failure returns rc 1
ok   registry failure returns rc 1, still updates plugins and validates profiles
ok   registry metadata with invalid version is rejected
ok   --check registry failure returns rc 1 without installing or stopping service
ok   stale .dsh-* temp directory is removed on update
ok   stale .dsh-* cleanup failure warns and does not silently ignore
ok   unwritable prefix uses sudo; SUDO_PASS is stdin-only and not printed
ok   missing sudo gives a clear error and rc 1
ok   --restart restarts dsh-web when requested
ok   restart failure returns rc 1
```

`./tests/smoke.sh` (rc=0):

- All syntax checks pass, including `bash dsh-update`.
- `dsh-update --help: dsh-update — update DeepSeek Harness (DSH) itself and its profile plugins`.
- Install backup-conflict regression, `oc-pair`, `oc-update`, `dsh-update`, and `dsh-pair` regressions pass; final rc=0.
- Test suite used temporary `HOME` and `DSH_PREFIX` only; real `~/.dsh` and `~/.local` were not touched.

## Commit and Push

- Implementation commit: `4a66baf` (`dsh-update: add hold/unhold and fix update/exit-code issues`)
- Pushed to `origin/master`: `315910b..4a66baf  master -> master`
- A follow-up commit adds this handoff file.
- Unrelated untracked `handoff/HANDOFF-sudo-run-audit.md` was left untouched.

## Unresolved / Notes

- `shellcheck` was unavailable on this host; only `bash -n`, `sh -n`, the stub regression suite, and `tests/smoke.sh` were run.
- No real DSH update/network operation was executed, per the requirement to use stubs and temporary state only.