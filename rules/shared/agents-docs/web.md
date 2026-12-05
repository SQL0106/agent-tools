# 通法细节：Web 搜索与抓取（deepseek / fetch / ddg）

> 从 `~/.config/opencode/AGENTS.md` 拆出（2026-11-19），**原文照录、未改语义**。用到时按需 `read`，不要凭印象引用。
> 常驻硬规则与总索引见 `~/.config/opencode/AGENTS.md`。

## Web 搜索与抓取
- **首选 `deepseek.search`**（中文/时效性最好，不走本机出口 IP，不会被「IP 不干净」拦）。支持 `site:` / `-site:` / `"精确短语"` / `-词` / `lang:zh,en` / `after:2026` / `before:2026-06-01`；返回标题/URL/摘要/`authority`/`rerank_score`/发布时间，`need_content=true` 可带正文。实现：`~/.config/opencode/mcp/deepseek/server.py`。
- **抓网页**：先用内置 `webfetch` 或 `fetch` MCP；抓不下来（反爬/JS 渲染/Paywall）再用 `deepseek.fetch`。
- **计费**：Search / Fetch 各 **5 元 / 1000 次**，成功且有结果才计费。批量前先 `deepseek.balance`；余额 < 0.1 元停下问用户，不要空烧。
- `duckduckgo` MCP 已于 2026-10-27 停用（出口 IP 被判不干净）。回开：`python3 ~/.agent-oc/oc-mcp-toggle.py duckduckgo on`。无 ddg 时兜底：`deepseek.search` → 直连已知 URL → 问用户。
- Key 复用 opencode 的 DeepSeek 凭证（`~/.local/share/opencode/auth.json` 的 `deepseek.key`，或 `DEEPSEEK_API_KEY`）；**key 值不得打印/落盘/提交**。
