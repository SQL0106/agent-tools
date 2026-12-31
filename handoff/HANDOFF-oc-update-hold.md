# HANDOFF — oc-update hold/unhold, design fixes, and backup cleanup

- Package: `oc-update-hold` (new package, 2026-12-31)
- Status: complete — tests pass, implementation pushed to `origin/master`

## Goal

Per the user request:

1. Add `hold` / `unhold` to `bin/oc-update` while preserving `-h|--help` and the default update behavior.
2. Review `bin/oc-update` for real design problems and fix them without over-refactoring.
3. Keep help, README, and tests in sync.
4. Test using only temporary state and PATH stubs (no real upgrade, no network install, no changes to `~/.agent-oc`).
5. Delete only `/home/SQL916/.agent-oc/opencode-2.6.1.bak`.

All newly added/modified script output messages, help/usage text, comments, tests, README text, and this handoff are in standard English.

## Changed Files

- `bin/oc-update`
  - Added `hold` and `unhold` subcommands, with the hold state stored in `$WORK/hold` (`WORK="${OC_UPDATE_WORK:-$HOME/.agent-oc}"`).
  - While held, the metadata fetch and binary update are skipped; plugin update/check and the timeout patch still run.
  - If the active version differs from the recorded hold, prints a clear warning and rewrites the hold to the active version, keeping that version.
  - If the active version cannot be parsed, `hold` refuses to record it (exit 1); a held update keeps the existing hold and warns.
  - Added full help output: Usage, Environment, State, Behavior, and Exit status. Unknown arguments or extra arguments print usage and exit 2.
  - SUDO selection no longer special-cases `/usr/local/bin/opencode`; it checks whether the actual target directory/file is writable for both npm and standalone paths. `SUDO_PASS` is still passed to `sudo` via stdin only and never printed.
  - Standalone updates now verify the backup before removing older backups; backup failure warns and aborts the binary replacement, keeping the cache. New backups are created as the current user (avoiding new root-owned files); root-owned legacy backups are removed with `run_root` when available or produce a warning.
  - Backup naming remains `opencode-backup-<version>`; reruns overwrite the same-version backup atomically and are idempotent.
  - npm install now checks the install exit code and verifies the installed version; version mismatch/failure sets a non-zero exit.
  - Exit status is now consistent: 0 = success (including up to date, held, hold/unhold, help); 1 = binary update failure or plugin update failure; 2 = invalid arguments. Plugin check and the timeout patch remain best-effort.
  - Post-upgrade shadow check is suppressed while held and when the binary update failed, avoiding misleading warnings.
  - Timeout patch lookup prefers `$WORK/patch-supermemory-timeout.py`, with a fallback to `$HOME/.agent-oc/patch-supermemory-timeout.py` when `OC_UPDATE_WORK` is overridden.
  - `ver_of` now parses the first non-empty line, strips a leading `v`, and validates the version shape; metadata JSON parsing accepts optional whitespace and validates the extracted version.
  - Plugin update/check and post-check use the resolved active opencode path.
- `tests/oc-update.sh` (new)
  - 14-pass regression suite using a temporary `HOME`, `OC_UPDATE_WORK`, fake `OC_BIN`, and PATH stubs for `curl`/`sudo`/`cp`/opencode. No real upgrade, network access, or real state changes.
  - Covers: help content, unknown/extra args, default up-to-date path, standalone update with verified backup/pruning/cache cleanup, hold idempotency, held skip of curl/binary while plugins run, unhold idempotency, unhold resume, hold mismatch, unrecognized active version, metadata failure, backup failure, and plugin update failure.
- `tests/smoke.sh`
  - Added the `oc-update` regression test block.
- `README.md`
  - Updated the `oc-update` row to mention `hold`/`unhold` behavior.
  - No separate `docs/oc-update.md` was added because `--help` is comprehensive and the task asked not to over-expand documentation.

## Key Design Tradeoffs

- **Hold state is version-based**, not a bare flag: it records the active version so manual version switches are detected, warned about, and adopted as the new held version.
- **Held mode skips metadata/network entirely**, so it works offline and cannot accidentally update the binary; plugin updates still run as requested.
- **Binary/plugin update failures return non-zero**, while plugin status checks and the timeout patch keep warning-only best-effort behavior, matching the documented rule in `--help`.
- **Backup safety**: old backups are pruned only after a new non-empty backup is successfully created and moved into place. Backup failure aborts the binary swap and preserves the downloaded cache.
- **No new dependencies**: bash plus existing host tools only.

## Verification Evidence

Syntax and lint:

- `bash -n bin/oc-update` → ok
- `bash -n tests/oc-update.sh` → ok
- `sh -n tests/smoke.sh` → ok
- `shellcheck` → not installed on this host (`shellcheck not installed`)

`./tests/oc-update.sh` (rc=0):

```text
ok   help lists usage, hold/unhold, state file, and exit status
ok   unknown argument rejected with usage and rc 2
ok   extra arguments rejected with rc 2
ok   default up-to-date path runs plugins and timeout patch
ok   standalone update installs, backs up, prunes old backup, clears cache
ok   hold records active version and is idempotent
ok   held update skips curl and binary swap, still updates plugins
ok   unhold removes hold and is idempotent
ok   unhold resumes metadata check and binary update
ok   hold mismatch warns, updates hold to active, keeps binary
ok   hold rejects an unrecognized active version
ok   metadata failure returns rc 1 and still runs plugins
ok   backup failure leaves binary intact, keeps cache, returns rc 1
ok   plugin update failure returns rc 1, plugin check still runs
```

`./tests/smoke.sh` (rc=0):

- All syntax checks pass (including `bash oc-update`).
- `--help` output for all tools, including `oc-update --help: oc-update — update the opencode binary and plugins`.
- All read-only self-checks, install backup conflict regression, `oc-pair`, `oc-update`, and `dsh-pair` regressions pass (`39 items, fail=0`, final rc=0).

Tests used temporary `OC_UPDATE_WORK` and fake `OC_BIN`; real `~/.agent-oc` was not modified.

## Commit and Push

- Implementation commit: `0f14f81` (`oc-update: add hold/unhold and fix update/backup/exit-code issues`)
- Pushed to `origin/master`: `1327b19..0f14f81  master -> master`
- A follow-up commit adds this handoff file.

## Deletion Result

- Deleted exactly `/home/SQL916/.agent-oc/opencode-2.6.1.bak` (262,917,112 bytes) per the explicit user instruction.
- Confirmed the path no longer exists after deletion.
- Left all other files untouched, including `/home/SQL916/.agent-oc/opencode-backup-2.5.1` and other backups/state files.

## Unresolved / Notes

- `shellcheck` was unavailable on this host; only `bash -n` and the stub regression suite were run.
- The npm global install branch and sudo execution path were reviewed but not exercised end-to-end by stubs; standalone behavior, backup handling, hold/unhold, and exit codes are covered.
- The existing root-owned legacy backup `/home/SQL916/.agent-oc/opencode-backup-2.5.1` was left untouched as instructed. Future cleanup by the script removes such legacy backups via `run_root` when sudo is needed/available, otherwise it warns.