---
name: Session Search
description: Use when searching this machine's opencode chat history (session list, keyword search, messages/parts by seq, parent/child session tree). Read-only CLI `session-search`; never hand-write Python; never touch the network.
---

# Session Search

## When to use

- The user asks about "that session earlier", "where did we leave off", or "which chat contains this line".
- You need an old decision or old command output without reading the whole history.
- You need to confirm parent/child (subagent) relationships and failure states.
- Do **not** use `och` (v1 schema, broken); do not write one-off Python + `sqlite3` SQL every time.

## Commands

```sh
session-search list [--limit N] [--dir PATH]
session-search search <kw>... [--limit N]
session-search show <session-id> [--seq-from A] [--seq-to B] [--types text,tool,reasoning]
session-search tree <session-id>
```

The global `--json` flag may be placed anywhere and emits machine-readable JSON. Default output is single-line/truncated, which suits pipes and keeps context usage low.

- `list`: newest `time_updated` first, printing `updated session-id agent state title directory`. `--dir` matches that directory or any of its subdirectories.
- `search`: full-text match over title + message body + parts (tool output/reasoning), returning the session line plus the first hit snippet. Short ASCII terms (`NPU`/`ASR`/`npu`, i.e. <=3 chars or all uppercase) match on word boundaries so `input` does not hit `npu`; CJK terms match as substrings.
- `show`: prints messages and parts ordered by `seq`; `--types` filters part types (`text`/`tool`/`reasoning`; user/system messages count as `text`); each entry is truncated to 300 chars by default, `--max-chars` adjusts that, `--full` disables truncation. A unique session-id prefix is accepted.
- `tree`: expands the whole parent/child tree from the top-level ancestor, child sessions sorted by creation time, and prints the path to the target session.

## Real output

```text
$ session-search list --limit 3
2026-12-05 18:40  ses_dba3735bbffe73F0dha9Qq3H1d  general    suspended    digest 容量与可见性  /home/<user>
2026-12-05 18:40  ses_dba3735c2ffeqYjjpGYhpVXbHl  general    suspended    子代理失败机械化  /home/<user>
2026-12-05 18:40  ses_dba3735c8ffeAyi26f4b3NMegf  general    suspended    聊天记录查询 skill  /home/<user>

$ session-search search NPU --limit 5
2026-12-05 18:40  ses_dba3735bbffe73F0dha9Qq3H1d  general    suspended    digest 容量与可见性  /home/<user>
    [seq=34 assistant/tool] …9: - [2026-12-05] NPU 转写会话（`ses_dbb9ffe9effe945PUkPXpfK12b`）恢复：4 个子代理因跨会话共享配额 429 全灭…
2026-12-05 18:36  ses_dbb9ffe9effe945PUkPXpfK12b  build      interrupted  手机NPU转写方案  /home/<user>/proj
    [title] 手机NPU转写方案
…

$ session-search show ses_dbb9ffe9effe945PUkPXpfK12b --seq-from 335 --seq-to 345
# ses_dbb9ffe9effe945PUkPXpfK12b  手机NPU转写方案
[342] user 2026-12-05 18:27
  继续，拆apk的可以先做能力图
[343] assistant 2026-12-05 18:27
  (reasoning) The user says: continue, the APK teardown can first build a "capacity map" (能力图). All 4 subagents hit rate limit…
  (tool) shell: which apkcap capdb 2>&1; …[error] => /home/<user>/.local/bin/<tool> …
(2 message(s))

$ session-search tree ses_dbb9ffe9effe945PUkPXpfK12b
ses_dbb9ffe9effe945PUkPXpfK12b  interrupted  手机NPU转写方案  2026-12-05 12:04
  - ses_dba6e101cffem8vXSSqTKsKC9q  failed  调研本机离线 ASR  2026-12-05 17:38
  - ses_dba6e101dffe8fAftTRvs3L99y  failed  调研在线 ASR API  2026-12-05 17:38
  - ses_dba6e1018ffeS1abHDvCiVznVl  failed  调研厂商与消费级转写  2026-12-05 17:38
  - ses_dba6ceb7cffe14ZCuo3QhArM04  failed  拆 APK 查转写能力  2026-12-05 17:39
```

## Why it beats hand-written Python

1. **Fixed conventions**: state classification (archived/suspended/failed/interrupted/busy/idle), time format, truncation length and snippet centering are unified, so the output does not change shape from one query to the next.
2. **Fewer mistakes**: handles the JSON shapes of `session_message.data` and `session_part.data` plus the many forms of tool `state.error/content/output`; hand-written queries routinely miss parts or dump raw JSON.
3. **Saves context**: truncation + hit snippets by default, so the whole history never floods context; use `--json` only when you need structure.
4. **Fewer commands**: one command covers "find the session -> read the snippet -> expand messages -> view the subagent tree", with no schema to memorize.
5. **Safe**: opens the DB read-only with `mode=ro`; writes no files, makes no network requests, reads/prints no environment variables or credentials.

## Read-only guarantee

- The connection string is fixed to `file:~/.local/share/opencode/opencode.db?mode=ro`, and the code contains no INSERT/UPDATE/DELETE/DDL.
- Does not modify, delete or compact any session, and does not touch `-wal`/`-shm` content.
- Measured: the DB md5 is identical before and after each command; the DB itself is continuously written by a running opencode, so hashes differ across moments — the criterion is that a matching before/after pair is identical.

## Notes

- `seq` has gaps after compaction; `show --seq-from/--seq-to` returns only messages that actually exist, and the trailing `(N message(s))` is the true count.
- `search --limit` counts matching sessions, not scanned rows; internally it over-fetches candidates and then re-checks word boundaries.
- Use `show --full` when you need complete tool output; extremely long output may still be spilled to disk by opencode itself, leaving only a summary/pointer in the DB.