# session-search

只读检索本机 opencode 会话的 CLI。技能说明的源文件在
[`../skills/session-search/SKILL.md`](../skills/session-search/SKILL.md)，`install.sh`
会把它 symlink 到 opencode 的技能目录。

**源码**：`bin/session-search`（Python 3 标准库，无第三方依赖）。

## 何时用

- 用户问「之前那个会话」「上次聊到哪」「某句话在哪个聊天里」。
- 需要翻旧决策/旧命令输出，但不想整段读历史。
- 需要确认父子会话（子代理）关系与失败状态。

不要用 `och`（v1 schema，新库请用本工具），也不要每次临时写 Python + `sqlite3` 拼 SQL。

## 命令

```sh
session-search list [--limit N] [--dir PATH]
session-search search <kw>... [--limit N]
session-search show <session-id> [--seq-from A] [--seq-to B] [--types text,tool,reasoning]
session-search tree <session-id>
```

全局 `--json` 可加在任意位置，输出机器可读 JSON。默认输出单行/截断，适合管道与低上下文占用。

- `list`：按 `time_updated` 倒序，输出 `更新时间 会话ID agent 状态 标题 目录`。`--dir` 匹配该目录或其子目录。
- `search`：标题 + 消息正文 + part（工具输出/reasoning）全文匹配，返回会话行和首个命中片段。
  ASCII 短词（≤3 字符或全大写）按词边界匹配，避免 `input` 误命中 `npu`；中文按子串。
- `show`：按 `seq` 输出消息与 part；`--types` 过滤 part 类型（用户/系统消息归入 `text`）；
  默认每条截断 300 字符（`--max-chars` 调整，`--full` 不截断）；支持唯一 session-id 前缀。
- `tree`：从顶层祖先展开整棵父子树，子会话按创建时间排序，并打印目标路径。

示例：

```text
$ session-search list --limit 3
2026-12-05 18:40  ses_...  general  suspended  digest 容量与可见性  /home/<user>

$ session-search search NPU --limit 5
2026-12-05 18:36  ses_...  build  interrupted  手机NPU转写方案  /home/<user>/proj
    [title] 手机NPU转写方案
```

## 数据源与优先级

- 固定读 `~/.local/share/opencode/opencode.db`（可用 `--db` 覆盖，见 `--help`）。
- 连接串 `file:<db>?mode=ro`，只读打开；不改 session、不删除、不压缩、
  不触碰 `-wal`/`-shm` 内容。
- 没有别的数据源，也不联网；不读取/打印任何环境变量或凭据。
- 旧版本（v1 schema）的库用 `och`；本工具面向当前 schema。

## 安全约束

- 代码里没有 INSERT/UPDATE/DELETE/DDL。
- 不写文件、不发网络请求。
- 输出可能包含历史对话内容：按需 `--limit` / `--max-chars`，不要把整段历史灌进上下文。

## 注意

- `seq` 会因 compaction 出现空洞；`show --seq-from/--seq-to` 只返回实际存在的消息，
  末尾 `(N message(s))` 是真实条数。
- `search` 的 `--limit` 是命中会话数，不是扫描行数。
- 需要完整工具输出时用 `show --full`；极长输出仍可能被 opencode 自身落盘，DB 里只存摘要/指针。