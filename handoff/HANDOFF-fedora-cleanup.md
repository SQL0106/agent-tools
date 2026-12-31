# HANDOFF — Fedora cleanup of pointed leftovers

- Package: `fedora-cleanup` (2026-12-31)
- Status: complete — all six pointed items existed as expected, were deleted, and post-checks passed.
- Scope: Fedora host (`rsh fedora`); no changes to `~/agent-tools/bin/archive-scan-compress`.

## Deletions

- `/usr/local/lib/opencode-cli.broken-2.7.0-20261231-2125` — root-owned dir; deleted via `~/agent-tools/bin/sudo-run` (`sudo-run` on Fedora) with password only from its existing structured source (not printed/argv).
- `/usr/local/bin/.opencode-8qOgnMKv` — root-owned symlink to `../lib/node_modules/@opencode/cli/bin/opencode.exe`; deleted via `sudo-run`.
- `/usr/local/bin/.opencode2-bIZarCkn` — root-owned symlink to the same target; deleted via `sudo-run`.
- `/home/SQL916/.local/bin/oc-update.sh` — old Nov 11 script; pre-check found no references in rc/profile/config startup files or `~/.local/bin/*` beyond itself and an old backup comment; deleted.
- `/home/SQL916/.zshrc.bak-20261231-npmhold` — deleted after confirming current rc `upgrade` aliases contain no `sudo npm update &&`.
- `/home/SQL916/.bashrc.bak-20261231-npmhold` — same condition; deleted.

No named item was missing/skipped.

## Verification (after cleanup)

- Deleted paths: all six `ABSENT`.
- `/usr/local/bin/opencode` → `../lib/node_modules/@opencode/cli/bin/opencode.exe` (unchanged); `/usr/local/bin/opencode --version` → `opencode v2.5.1`.
- `/usr/local/lib/node_modules/@opencode` contains only `cli`; `cli/package.json` version `2.5.1`; no `.cli-*` temp entries.
- Interactive zsh `oc-update hold` → `==> Already holding opencode 2.5.1 (hold file: /home/SQL916/.agent-oc/hold)`; `readlink -f "$(command -v oc-update)"` → `/home/SQL916/agent-tools/bin/oc-update`.
- `zsh -ic 'alias upgrade'` and `bash -ic 'alias upgrade'` show the current `sudo dnf upgrade ... && oc-update && dsh-update ...` alias with no `sudo npm update`.
- Targeted residual scan (`.cli-interrupted-*`, `.cli-*`, `.opencode-*`, `.opencode2-*`, `opencode-cli.broken-*`) in `/usr/local/lib`, `/usr/local/lib/node_modules`, `@opencode`, `/usr/local/bin`, `~/.local/bin`, `~/` found no deleted-class temp remnants. Only existing logs were reported and left untouched: `~/.opencode-notify.log` (empty) and `~/.opencode-supermemory.log` (6.6 MB, active log file, not clearly temp).

## Unresolved / Next steps

- None for this package.