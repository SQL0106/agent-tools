# HANDOFF — agent-tools-ownership-doc

## 目标
在 `~/agent-tools/AGENTS.md` 的 `## Tool ownership` 表格中补上 `bin/archive-scan-compress` 行，其余不动。

来源：
- 【用户原话】「加」（针对上一包验收提出的「Tool ownership 表里还没加 `archive-scan-compress` 一行」）
- 【主会话初读】目标为英文风格表格行，说明扫描档案图片/PDF 原地压缩、默认 dry-run、`--apply` 才改文件
- 【子代理实测】`AGENTS.md` 表格列格式为 `| Directory / file | Description |`；`bin/archive-scan-compress` header 与 `--help` 确认：jpg/jpeg/png → AVIF q=80（保留 metadata/alpha），仅纯图片扫描 PDF → JPEG q=90 重嵌入；默认 `--dry-run`，`--apply` 才修改文件；非匹配文件不触碰

## 改动
仅 `AGENTS.md` 增加一行（位于 `bin/net-verify` 之后、`rules/shared/` 之前）：

```
| `bin/archive-scan-compress` | In-place compression of self-scanned archive images (jpg/png → AVIF) and image-only PDFs; dry-run by default, `--apply` modifies files, see `--help` |
```

## 验证证据
- `git -C ~/agent-tools diff --check`：无输出（rc=0）
- `git diff`：仅 `AGENTS.md` 一个 `+` 行（见上）
- 表格列数：`awk` 检查第 41–52 行每行 3 个 `|`，新增行一致
- `bash tests/smoke.sh`：`40 items, fail=0`，各回归项均 ok

## 未决
无。

## 下一步
已 commit + push；工作区干净、`HEAD == origin/master`；已运行 `bash ~/.agent-memory/tools/memsync.sh` 检查无 WARN。

## 上下文评估
单行文档补录，范围极小，无设计或代码风险；未扩写其他章节。上下文消耗可控。