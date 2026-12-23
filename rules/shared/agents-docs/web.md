# 通法细节：Web 搜索与抓取（2026-12-23 起）

> 从 `~/.config/opencode/AGENTS.md` 拆出（2026-11-19），**原文照录、未改语义**。用到时按需 `read`，不要凭印象引用。
> 常驻硬规则与总索引见 `~/.config/opencode/AGENTS.md`。

## Web 搜索与抓取
- **默认不用 `deepseek.search` / `deepseek.fetch`**（2026-12-23 用户指令：按次计费、花钱，尤其搜国内问题不要用；此前「首选 deepseek.search」的规则作废）。只有用户明确点名才用；调用前先 `deepseek.balance`，余额 < 0.1 元停下问用户，key 值不得打印/落盘/提交。
- **首选内置 `websearch`**；**抓网页**用内置 `webfetch`（或 `websearch` 返回的官方/一手 URL 直接抓）；官方统计、公告、PDF 优先。
- 反爬/JS 渲染/Paywall 抓不下来时：换官方镜像、换搜索关键词、换别的来源交叉核对；查不到就写 `UNAVAILABLE`，不空烧付费接口。
- `duckduckgo` MCP 已于 2026-10-27 停用（出口 IP 被判不干净）。回开：`python3 ~/.agent-oc/oc-mcp-toggle.py duckduckgo on`。
- 子代理派发时明确告知：使用内置 `websearch`/`webfetch`，不要调用 `deepseek.search`/`deepseek.fetch`。
