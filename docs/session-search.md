# session-search

Read-only CLI for searching local opencode sessions. The skill description's source file is
[`../skills/session-search/SKILL.md`](../skills/session-search/SKILL.md); `install.sh`
symlinks it into the opencode skills directory.

**Source**: `bin/session-search` (Python 3 stdlib, no third-party dependencies).

## When to use

- The user asks "that earlier session", "where did we leave off", "which chat was that line in".
- You need old decisions or command output without reading whole stretches of history.
- You need to confirm parent/child (subagent) relationships and failure states.

Do not use `och` (v1 schema; use this tool for current DBs), and do not hand-roll Python + `sqlite3` SQL each time.

## Commands

```sh
session-search list [--limit N] [--dir PATH]
session-search search <kw>... [--limit N]
session-search show <session-id> [--seq-from A] [--seq-to B] [--types text,tool,reasoning]
session-search tree <session-id>
```

Global `--json` can be added anywhere and emits machine-readable JSON. Default output is one line per item and truncated, suited to pipes and low context usage.

- `list`: sorted by `time_updated` descending, printing `updated-at session-id agent status title directory`. `--dir` matches that directory or its subdirectories.
- `search`: full-text match over title + message bodies + parts (tool output/reasoning), returning the session line and the first hit snippet.
  ASCII short words (≤3 chars or all caps) match on word boundaries so `input` does not hit `npu`; Chinese matches as a substring.
- `show`: prints messages and parts by `seq`; `--types` filters part types (user/system messages count as `text`);
  each item is truncated to 300 chars by default (`--max-chars` to adjust, `--full` for no truncation); unique session-id prefixes are accepted.
- `tree`: expands the whole parent/child tree from the top ancestor, sorts children by creation time, and prints the target path.

Example:

```text
$ session-search list --limit 3
2026-12-05 18:40  ses_...  general  suspended  digest 容量与可见性  /home/<user>

$ session-search search NPU --limit 5
2026-12-05 18:36  ses_...  build  interrupted  手机NPU转写方案  /home/<user>/proj
    [title] 手机NPU转写方案
```

## Data source and precedence

- Always reads `~/.local/share/opencode/opencode.db` (override with `--db`, see `--help`).
- Connect string `file:<db>?mode=ro`, opened read-only; no session changes, no deletes, no compaction,
  no touching `-wal`/`-shm` contents.
- No other data source and no network access; does not read or print any environment variable or credential.
- For old v1-schema DBs use `och`; this tool targets the current schema.

## Security constraints

- No INSERT/UPDATE/DELETE/DDL anywhere in the code.
- Writes no files and makes no network requests.
- Output may contain past conversation: use `--limit` / `--max-chars` as needed; do not pour whole histories into context.

## Notes

- `seq` has gaps after compaction; `show --seq-from/--seq-to` returns only messages that actually exist,
  and the trailing `(N message(s))` is the real count.
- `search --limit` counts matching sessions, not scanned rows.
- Use `show --full` when you need complete tool output; very long output may still be spilled to disk by opencode itself, leaving only a summary/pointer in the DB.