# 通法细节：GitHub CLI (gh) 与禁 curl 硬规则

> 从 `~/.config/opencode/AGENTS.md` 拆出（2026-11-19），**原文照录、未改语义**。用到时按需 `read`，不要凭印象引用。
> 常驻硬规则与总索引见 `~/.config/opencode/AGENTS.md`。

## GitHub CLI (gh) —— **硬规则：GitHub 域禁用 curl**
- `gh` 已登录（OAuth token `gho_`，非经典 PAT）：13 个 scope = `admin:public_key, admin:repo_hook, admin:ssh_signing_key, delete:packages, gist, notifications, project, read:org, repo, user, workflow, write:discussion, write:packages`（`workflow` 已含，可 push `.github/workflows`）。token 明文存 `~/.config/gh/hosts.yml`（目录 700 / 文件 600，登录用了 `--insecure-storage`，因主机 gnome-keyring inactive，**OAuth 自动续期**）；撤销/查看在 https://github.com/settings/applications 。**不要用 `export GH_TOKEN`**（会泄给所有子进程）。加权限：`GH_BROWSER=true gh auth refresh -h github.com --insecure-storage -s <scopes>`（无 `-w`），减权限用 `--remove-scopes`。
- **遗留待办**：GitHub 上旧经典 PAT（`ghp_`）**需本人手动撤销** → https://github.com/settings/tokens （本地已无副本）。匿名只有 60 次/小时。
- git（clone/fetch/push）不走 gh，全部走 **SSH**（`git@github.com:SQL0106/<repo>.git`；`~/.ssh/config` 把 `github.com` 固定到 `ssh.github.com:443`，代理不放 22 端口）。
- **判域优先**：目标属于 GitHub（`api.github.com`、`github.com`、`raw.githubusercontent.com`、`codeload.github.com`、`objects.githubusercontent.com`、`ghcr.io`、`*.githubusercontent.com`）→ **立即切 `gh`，不要先想"取一个 URL"**。
- 映射表（照用，别现编）：
  - PR / issue / repo / release / run / workflow → `gh pr|issue|repo|release|run|workflow …`
  - 任意 REST 端点 → `gh api <path>`，配 `--jq`、`-f`/`-F`、`--paginate`、`-X PATCH`
  - 原始文件内容 → `gh api -H "Accept: application/vnd.github.raw" repos/{owner}/{repo}/contents/<path>`
  - 下载 release 资产 → `gh release download <tag> -R <owner>/<repo> -p '<glob>'`（**不要 curl -L 资产 URL**）
  - 搜索代码/仓库/issue → `gh search code|repos|issues`
  - 附件/日志 → `gh run view --log`、`gh api <run>/logs`
  - 认证态切换 → `gh auth switch`；取 token 只在内部用 `gh auth token`
- **为什么禁 curl**（用户 2026-10-26）: 匿名 curl 打 api.github.com 只有 **60 次/小时/IP**（gh 认证 5000），一撞限就 403，白卡很久；且 curl 要把 token 拼进命令行。用户原话：「总是在curl rate limit卡半天」。
- **自检**：出现 `curl` + 上述任一 GitHub 域名 = 违规，必须改写。若 `gh` 真做不到（极罕见），必须在回复里写明「为什么 gh 不行」，不得静默降级。
- 取 token 只在内部用 `gh auth token`，**绝不打印/落盘/提交**。
