# HANDOFF — Fedora interrupted npm install cleanup

- Package: `fedora-interrupted-cleanup` (2026-12-31)
- Status: complete — target path was already absent; no deletion was needed or performed; Fedora opencode state re-verified.
- Follow-up to: `HANDOFF-fedora-npm-hold-fix.md` unresolved item.

## Goal

Remove the stale npm-interrupted directory `/usr/local/lib/node_modules/@opencode/.cli-interrupted-2.7.0-20261231` on Fedora, if present, without touching any other file or directory; verify the opencode npm layout afterwards.

## Read-only pre-check

On the Fedora host (verified `hostname` = `fedora`, `/etc/os-release` = Fedora Linux 45), using `rsh`:

- Target directory: **ABSENT**.
  - `ls -lad /usr/local/lib/node_modules/@opencode/.cli-interrupted-2.7.0-20261231` → `No such file or directory`
  - `[ -e ... ]` → `ABSENT`
  - Size: N/A (path does not exist)
- Parent `/usr/local/lib/node_modules/@opencode`: `drwxr-xr-x. root root 6 Dec 31 21:19 ...`, contains only `cli/`.
- `@opencode` contains no `.cli-interrupted-*` entries at all (`ls -lad /usr/local/lib/node_modules/@opencode/.cli-interrupted-*` → no match).
- Global npm root check (`npm root -g` → `/usr/local/lib/node_modules`; `ls -la /usr/local/lib/node_modules` → only `@openai` and `@opencode`; `ls -lad /usr/local/lib/node_modules/.cli-interrupted-*` → no match). No other sibling interrupted-install remnants found.
- `@opencode/cli` contents: `bin`, `node_modules`, `package.json`, `postinstall.mjs`; nested `node_modules/@opencode` contains only the four platform packages (`cli-linux-x64`, `cli-linux-x64-baseline`, `cli-linux-x64-baseline-musl`, `cli-linux-x64-musl`) — normal installed layout, no `.cli-interrupted-*`.

The parent directory mtime is `2026-12-31 21:19:49 +0800`, suggesting the entry may have been removed after the earlier handoff was written; the cause is not determined from this check. Per scope, no search or cleanup outside the named path/global npm root was performed.

## Operation

- None. Target path did not exist; sudo/git/other paths were not touched.
- No deletion was performed because there was nothing at the named path; deletion scope was strictly limited to that one directory.

## Post-check verification

- Target directory: still ABSENT (`[ -e ... ]` → `ABSENT`).
- `ls -la /usr/local/lib/node_modules/@opencode` → only `cli` (`drwxr-xr-x. root root 84 Dec 24 22:24 cli`), parent metadata unchanged.
- `/usr/local/bin/opencode` → `../lib/node_modules/@opencode/cli/bin/opencode.exe`; `readlink -f` → `/usr/local/lib/node_modules/@opencode/cli/bin/opencode.exe`.
- `opencode --version` → `opencode v2.5.1`.

## Result

- Cleanup item is effectively satisfied: the interrupted directory is not present on Fedora, no other `.cli-interrupted-*` remnants exist under the global npm package root, and Fedora opencode remains at `v2.5.1` with a valid symlink.
- No repository code changes. This handoff file is the only tracked addition (repo convention tracks handoff files; committed alone).

## Unresolved / Next steps

- None for this package. Root cause of the directory's disappearance (e.g., prior manual/npm cleanup) is unverified, but the requested end state is confirmed.