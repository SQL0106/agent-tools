---
name: Session Search
description: 查本机 opencode 聊天记录（会话列表、关键词检索、按 seq 看消息/part、父子会话树）时使用。只读 CLI `session-search`，不手写 Python，不碰网络。
---

# Session Search

## 何时用

- 用户问「之前那个会话」「上次聊到哪」「某句话在哪个聊天里」。
- 需要翻旧决策/旧命令输出，但不想整段读历史。
- 需要确认父子会话（子代理）关系与失败状态。
- **不要**用 `och`（v1 schema，已坏）；不要每次临时写 Python + `sqlite3` 拼 SQL。

## 命令

```sh
session-search list [--limit N] [--dir PATH]
session-search search <kw>... [--limit N]
session-search show <session-id> [--seq-from A] [--seq-to B] [--types text,tool,reasoning]
session-search tree <session-id>
```

全局 `--json` 可加在任意位置，输出机器可读 JSON。默认输出单行/截断，适合管道与低上下文占用。

- `list`：按 `time_updated` 倒序，输出 `更新时间 会话ID agent 状态 标题 目录`。`--dir` 匹配该目录或其子目录。
- `search`：标题 + 消息正文 + part（工具输出/reasoning）全文匹配，返回会话行和首个命中片段。ASCII 短词（`NPU`/`ASR`/`npu` 等 ≤3 字符或全大写）按词边界匹配，避免 `input` 误命中 `npu`；中文按子串。
- `show`：按 `seq` 输出消息与 part；`--types` 过滤 part 类型（`text`/`tool`/`reasoning`，用户/系统消息归入 `text`）；默认每条截断 300 字符，`--max-chars` 调整，`--full` 不截断。支持唯一 session-id 前缀。
- `tree`：从顶层祖先展开整棵父子树，子会话按创建时间排序，并打印目标路径。

## 真实输出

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

## 比手写 Python 好在哪

1. **固定口径**：状态判定（archived/suspended/failed/interrupted/busy/idle）、时间格式、截断长度、片段居中都已统一，不会每次换一种输出。
2. **少犯错**：自动处理 `session_message.data`、`session_part.data` 的 JSON 结构与工具 `state.error/content/output` 多种形态；手写查询常漏 part 或把 JSON 原样吐出来。
3. **省上下文**：默认截断 + 命中片段，不把整段历史灌进上下文；`--json` 需要结构化时再取。
4. **少敲命令**：一条命令完成「找会话 → 看片段 → 展开消息 → 看子代理树」，无需记 schema。
5. **安全**：以 `mode=ro` 只读打开 DB；不写文件、不发网络请求；不读取/打印任何环境变量或凭据。

## 只读承诺

- 连接串固定 `file:~/.local/share/opencode/opencode.db?mode=ro`，代码中没有 INSERT/UPDATE/DELETE/DDL。
- 不改任何 session、不删除、不压缩、不触碰 `-wal`/`-shm` 内容。
- 实测每次命令前后 DB md5 一致；DB 本身会被运行中的 opencode 持续写入，因此不同时刻 hash 会变，判断标准是「同一对 before/after 相同」。

## 注意

- `seq` 会因 compaction 出现空洞；`show --seq-from/--seq-to` 只返回实际存在的消息，末尾 `(N message(s))` 是真实条数。
- `search` 的 `--limit` 是命中会话数，不是扫描行数；内部会多取候选再按词边界复核。
- 需要完整工具输出时用 `show --full`；极长输出仍可能被 opencode 自身落盘，DB 里只存摘要/指针。