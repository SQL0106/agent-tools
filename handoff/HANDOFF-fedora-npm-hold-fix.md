# HANDOFF — fedora npm-layout hold fix and oc-update npm branch repair

- Package: `fedora-npm-hold-fix` (2026-12-31)
- Status: complete — Fedora rc files fixed, npm-layout bug fixed, tests added and passing, commit pushed, Fedora pulled and re-verified.

## Goal

Make `oc-update hold` actually effective on Fedora, where opencode is installed as a root-owned npm global package, verify it with controlled tests on Fedora, fix any real npm-layout bug in `bin/oc-update`, add npm-layout regression coverage, and update docs/handoff.

## Root Cause

Fedora opencode layout:

- `/usr/local/bin/opencode -> ../lib/node_modules/@opencode/cli/bin/opencode.exe`
- global package: `/usr/local/lib/node_modules/@opencode/cli` (`@opencode/cli@2.5.1`, root-owned)
- active version: `opencode v2.5.1`
- hold state: `/home/SQL916/.agent-oc/hold` containing `2.5.1`

Two issues prevented the hold from having any effect on Fedora in practice:

1. **The actual Fedora update path did not consult hold state at all.** Both `~/.zshrc:122` and `~/.bashrc:19` defined `upgrade` as `sudo dnf upgrade -y && sudo flatpak update --appstream && sudo flatpak update -y && sudo npm update && oc-update && dsh-update && ...`. `sudo npm update` directly mutates the global npm package (`@opencode/cli`) and runs before `oc-update`; hold state is only read by `oc-update`, so on this update path the hold had no effect. `npm ls -g --depth=0` confirmed `@opencode/cli@2.5.1` was the only global npm package, so the separate `sudo npm update` step had no other purpose.
2. **Real npm-layout bug in `bin/oc-update`:** the npm install branch passed `--prefix "$(dirname "$NPM_GLOBAL_DIR")"`. For `NPM_GLOBAL_DIR=/usr/local/lib/node_modules/@opencode/cli` this evaluated to `/usr/local/lib/node_modules/@opencode`, so npm would install into a nested `@opencode/node_modules/@opencode/cli` tree instead of the global layout, then fail verification against the unchanged real `@opencode/cli/bin/opencode.exe`. The correct prefix is `/usr/local/lib` (three dirname levels up: `cli -> @opencode -> node_modules -> lib`).

The hold branch itself was verified on Fedora with the updated script: holding records `2.5.1`, a held run prints `Binary update skipped: held at opencode 2.5.1` and calls neither `curl` nor `npm`, keeps the binary at `v2.5.1` and the hold file at `2.5.1`, and only runs plugin update/check plus the timeout patch.

Other update paths checked read-only on Fedora: no user crontab, no crontab entries calling npm/opencode, no systemd user/system timers for npm/opencode (`dnf5-automatic` only handles system packages), no startup/profile `npm update`, no opencode config auto-update keys, and opencode's built-in update log records `OpenCode update available ... action=notify` (notification only). No other bypass path was found.

## Changed Files

### Fedora remote config (not in git)

- `/home/SQL916/.zshrc`
  - Backup: `/home/SQL916/.zshrc.bak-20261231-npmhold`
  - Diff: removed `sudo npm update && ` from `alias upgrade`.
  - Before: `alias upgrade="sudo dnf upgrade -y && sudo flatpak update --appstream && sudo flatpak update -y && sudo npm update && oc-update && dsh-update && { ~/.agent-memory/tools/memsync.sh || true; }"`
  - After: `alias upgrade="sudo dnf upgrade -y && sudo flatpak update --appstream && sudo flatpak update -y && oc-update && dsh-update && { ~/.agent-memory/tools/memsync.sh || true; }"`
- `/home/SQL916/.bashrc`
  - Backup: `/home/SQL916/.bashrc.bak-20261231-npmhold`
  - Same one-line removal of `sudo npm update && ` from `alias upgrade`.
- Both files pass `bash -n` / `zsh -n`; fresh interactive shells resolve the updated alias without `npm update`:
  - `zsh -ic 'alias upgrade'` → alias without `sudo npm update`
  - `bash -ic 'alias upgrade'` → alias without `sudo npm update`
- No other files on Fedora were modified. Untracked `~/agent-tools/bin/archive-scan-compress` was left untouched.

### `/home/SQL916/agent-tools` (commit `20449c0`)

- `bin/oc-update`
  - Added `OC_NPM_GLOBAL_DIR` and `OC_NPM_PREFIX` overrides (documented in `--help`) so npm-layout tests can run entirely in temporary directories.
  - Fixed npm install prefix derivation to `/usr/local/lib` by using three `dirname` levels above `/usr/local/lib/node_modules/@opencode/cli`.
  - Updated writability checks to cover `NPM_PREFIX`, `NPM_PREFIX/node_modules`, the `@opencode` scope directory, and the package directory.
  - npm install now calls `npm i --omit=optional --no-save --prefix "$NPM_PREFIX" "@opencode/cli@$latest"` and verifies `$NPM_GLOBAL_DIR/bin/opencode.exe`.
- `tests/oc-update.sh`
  - Added npm stub (`--prefix` handling, installs a fake `opencode.exe` with the requested version), sudo stub support for making a read-only test prefix writable, and isolated `OC_NPM_GLOBAL_DIR` per test (so the suite is host-independent on Fedora too).
  - Added tests 11–13:
    - npm layout `hold` records active version.
    - npm layout held update skips `curl` and `npm`, keeps version/hold, still runs plugin update/check and timeout patch.
    - npm layout `unhold` removes hold, then update calls `npm` with `--prefix <temp prefix>` and `@opencode/cli@9.9.9`, updates/verifies to `9.9.9`, and creates no nested `node_modules/node_modules`.
    - npm layout non-writable prefix uses sudo stub with the correct prefix and still verifies the new version.
- `tests/smoke.sh`
  - Updated the `oc-update` regression label to include `npm`.
- `README.md`
  - Documented that `oc-update` is the single updater for opencode (including Fedora's npm-global layout), that `upgrade` aliases must not run `sudo npm update` separately because it mutates the npm-global package independently of `hold`, and that npm `--prefix` is derived correctly.

## Verification Evidence

Local (realme container, agent-tools checkout):

- `bash -n bin/oc-update` → ok
- `bash -n tests/oc-update.sh` → ok
- `./tests/oc-update.sh` → 19/19 `ok` (rc 0):
  - existing help/args/up-to-date/standalone/hold/unhold/mismatch/failure cases (14)
  - `npm layout hold records active version`
  - `npm layout held update skips curl/npm, keeps version and hold, still updates plugins`
  - `npm layout unhold removes hold file`
  - `npm layout update after unhold calls npm with correct prefix and verifies version`
  - `npm layout non-writable prefix uses sudo stub, correct prefix, verifies version`
- `./tests/smoke.sh` → all checks pass, `39 items, fail=0` plus install/oc-pair/oc-update/sudo-run/dsh-update/dsh-pair regressions (rc 0).
- Tests use only temporary `HOME`/`OC_UPDATE_WORK`/`OC_NPM_GLOBAL_DIR` and PATH stubs; no network, no real `/usr/local` writes, no real `~/.agent-oc` changes.

Fedora (pulled `041827d..20449c0`, fast-forward only):

- `bash -n bin/oc-update && bash -n tests/oc-update.sh && bash tests/oc-update.sh` → all 19 `ok` (rc 0), including npm layout hold/unhold/sudo tests.
- Real hold state before/after verification: `oc-update hold` → `Already holding opencode 2.5.1` rc 0; `opencode --version` → `opencode v2.5.1`; `/home/SQL916/.agent-oc/hold` → `2.5.1` (untouched mtime `2026-12-31 21:16:56`, owner `SQL916:SQL916`).
- Controlled held `oc-update` on Fedora with stub `curl`/`npm`/`opencode` plugin/`python3`/`sudo` (real hold file, `SUDO_PASS` unset):
  - printed `Binary update skipped: held at opencode 2.5.1`
  - calls logged: only `OPENCODE plugin update`, `PYTHON /home/SQL916/.agent-oc/patch-supermemory-timeout.py`, `OPENCODE plugin check`
  - no `CURL`, `NPM`, or `SUDO` calls; binary remained `v2.5.1`; hold remained `2.5.1`.
- Real opencode symlink remains `/usr/local/bin/opencode -> ../lib/node_modules/@opencode/cli/bin/opencode.exe`; `readlink -f` → `/usr/local/lib/node_modules/@opencode/cli/bin/opencode.exe`; `npm ls -g --depth=0` → `/usr/local/lib` / `@opencode/cli@2.5.1`.
- Alias verification in fresh interactive shells: `zsh -ic 'alias upgrade'` and `bash -ic 'alias upgrade'` both show the alias with `sudo npm update && ` removed.
- Fedora backups exist: `~/.zshrc.bak-20261231-npmhold`, `~/.bashrc.bak-20261231-npmhold`.

Other host check:

- oneplus8: `opencode` is standalone `/home/SQL916/.opencode/bin/opencode` (`v2.6.7`); global npm is `/usr/lib` with only `corepack@0.36.0` and `npm@11.21.3` (`npm ls -g --depth=0`), no `@opencode/cli`; no `~/.agent-oc/hold`. Its `upgrade` aliases also contain `sudo npm update`, but that does not mutate opencode there; left untouched per instruction.

## Commit and Push

- Commit: `20449c0` (`oc-update: fix npm global prefix and cover npm hold layout; fedora alias cleanup`)
- Pushed: `041827d..20449c0  master -> master`
- Fedora `~/agent-tools` fast-forwarded to `20449c0` (`git status --short` shows only pre-existing untracked `bin/archive-scan-compress`).

## Unresolved / Notes

- Fedora still has a stale `/usr/local/lib/node_modules/@opencode/.cli-interrupted-2.7.0-20261231` directory left from an earlier interrupted npm update; left untouched because it is outside this package's scope.
- Backups `~/.zshrc.bak-20261231-npmhold` and `~/.bashrc.bak-20261231-npmhold` remain on Fedora for rollback and can be removed later if desired.
- If someone later re-adds `sudo npm update` or another direct npm/opencode updater to a shell alias, cron job, or service, hold will not cover that path; `oc-update` should remain the single updater. Opencode's built-in update check currently only logs `action=notify`.
- Fedora `opencode` binary remains `2.5.1` and was never upgraded during this work.