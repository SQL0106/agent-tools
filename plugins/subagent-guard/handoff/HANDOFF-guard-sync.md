# HANDOFF — subagent-guard vendored into agent-tools + English prompts

Date: 2026-12-12
Package: guard-sync (new session, no reused sessionID)

## Goal
1. Version-control the opencode `subagent-guard` plugin inside `~/agent-tools` and have
   `install.sh` install it as a symlink, so `upgrade` syncs it to all three machines.
2. Replace the long Chinese runtime prompts with concise English ones without changing
   the enforcement policy.

## What moved
- `~/.config/opencode/plugins/subagent-guard/` → `~/agent-tools/plugins/subagent-guard/`
  (whole directory, including `handoff/` and the two historical handoff files, unchanged).
- Back-reference is a symlink:
  `~/.config/opencode/plugins/subagent-guard -> /home/SQL916/agent-tools/plugins/subagent-guard`
- `~/.config/opencode/opencode.json` already points at that path (`plugins[].package`),
  so no config change was needed; the path resolves through the symlink.
- No other plugin, session or process was touched. opencode was NOT restarted.

## install.sh changes
- New vars: `PLUGIN_SRC=$SRC/plugins`, `PLUGIN_DEST=${AGENT_TOOLS_PLUGIN:-$HOME/.config/opencode/plugins}`,
  `PLUGIN_BAK=$PLUGIN_DEST/.bak-agent-tools-$STAMP`.
- Normal install now iterates `plugins/*` directories and calls `link_one` for each
  (`<name> (plugin)`), with the usual backup semantics; skips `.bak-*`, `__pycache__`, `node_modules`.
- `--check` covers it automatically (same `link_one` drift path). `--dry-run` too.
- `--rules` mode unchanged (rules only, does not touch plugins).
- Help text updated (plugin line + `AGENT_TOOLS_PLUGIN`), sed range `2,21` → `2,23`.
- `tests/install-backup.sh` (fake HOME) still passes 35/35; no symlink-count assertion existed,
  so no count update was needed. `tests/smoke.sh` untouched.

## Prompt rewrite (guard.js / index.js / integration.js)
Revision: the first English draft used `Do not switch provider/model, lower parallelism, or
take over (only for cross-provider, ...)`, whose parenthetical could be read as allowing a
takeover on cross-provider. Reworded so the provider-switch scope is one explicit clause and
`Never lower parallelism or take over` is a separate sentence.
English-only static strings; dynamic child description/reason untouched. Policy preserved:
- balance/quota → same provider+account and parent still answering = transient; retry the
  SAME session/model in place; switch provider/model **only** for a cross-provider setup, a
  daily limit, or a user-confirmed empty quota. Never lower parallelism or take over.
- 429 → back off, cut only NEW dispatches, never kill running subagents; to stop one, ask for
  a handoff then start a new subagent.
- misread instruction → fix prompt; tool/env error → change method.
- new package → new subagent without a sessionID; a sessionID only continues the same package.
- unlock only on one successful subagent result (completed/idle/output); ordinary messages
  incl. "continue" do not unlock; explicit "guard off"/exemptPatterns or the disable file.
- Dynamic reason is now capped at 140 chars in messages (`shortReason`); the stored reason
  in logs stays at 240.

### Block message size (reason "Reason text here", childID "ses_c")
| | chars | UTF-8 bytes | CJK |
|---|---|---|---|
| before | 586 | 1254 | yes |
| after | 937 | 939 | no |

Characters rise because English needs more glyphs; bytes drop 28% and the message is no
longer CJK. With the S1 reason `Free usage limit reached` (child `ses_child`) the after block
is 941 chars / 943 bytes; without the child suffix 931 chars / 933 bytes.
System reminder: 542 chars / 1160 bytes → 971 chars / 973 bytes (no CJK).

## Test / install output
```
$ node --check guard.js index.js integration.js selftest.js
syntax OK
$ npm test
...
26/26 passed
$ node integration.js
arm(error): armed=1 accepted=true
question while armed: allow
shell while armed: block
prompt 'continue': armed=1
shell after 'continue': block
prompt exemption: armed=0
shell after exemption: allow
INTEGRATION OK
```
New assertions: block message has no CJK, contains same provider+account / retry the SAME
session/model in place / switch provider+model only for cross-provider / never lower
parallelism or take over / 429 + handoff / new package without a
sessionID, and is < 950 chars.

```
$ ./tests/install-backup.sh
35 项，fail=0
$ ./install.sh
  插件: /home/SQL916/.config/opencode/plugins
  一致: subagent-guard (plugin) -> /home/SQL916/agent-tools/plugins/subagent-guard
$ ./install.sh --check
结果: 已全部一致          (exit 0)
$ ./install.sh --rules --check
结果: 已全部一致          (exit 0)   # 11 shared rule symlinks intact
```

## Unresolved / next
- The running opencode process still has the OLD module loaded; a reload/restart is required
  for the new strings to take effect. Restarts are user-only here — do not do it from an agent.
- `package.json` `files` still lists only `index.js`, `guard.js`; harmless for a path-loaded
  plugin. Add `integration.js`/`selftest.js` only if this is ever published to npm.
- README was intentionally not edited (out of this package's commit scope); the plugin dir is
  documented in this handoff and by `install.sh --help`.
