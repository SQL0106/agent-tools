# HANDOFF-prompt-writing-norms

## 目标
把「提示词/规则写作基本规范」写进共享规则层，并让规范本身成为提示词路由的一部分。

## 改动
- `rules/shared/agents-docs/general.md`：在 `## Git` 前新增 `## 提示词与规则写作` 小节（6 条原则化短句）：
  - 只写当前判据（情况 → 动作/不动作 → 验收），面向新对话；
  - 只写通用原则，具体事实/路径/实例留在本机或项目文档，靠索引路由；
  - 精简：一句一条、能删就删，不写辩解/过程史/旧版本补丁；
  - 可执行可验收：写判据和动作，不写「注意/重视」空话；
  - 机器能查的交给机制（脚本/hook/guard），提示词只放机器判不了的部分；
  - 自我约束：同样约束写提示词/改规则的人与 AI；改规则原地净改，历史交给 git。
- `rules/shared/AGENTS.md`（最小改动两处）：
  - 关键词路由行：`写代码/脚本/改英文文案 → general.md` 扩为 `写代码/脚本/写提示词/改规则/改英文文案 → general.md`；
  - 底部表格 `行为总则` 行描述补入「提示词/规则写作规范」。

## 证据
- `bash tests/smoke.sh`：全过，`SMOKE_RC=0`（40 items, fail=0；含各回归测试）。
- `./install.sh --rules --check`：`result: everything is consistent`，`RULES_RC=0`。
- `git diff --stat`：2 files changed, 10 insertions(+), 2 deletions(-)（仅上述两个规则文件）。
- 未打印密钥、未改其他文件、未重启服务。

## 未决
- 其他机器（fedora / oneplus8）需各自 `git pull` 后 `./install.sh --rules` 才能更新本地共享规则软链。
- 本改动尚未 commit/push（见下一步）。

## 下一步
- `git fetch` 确认无落后 → commit 上述两文件 + 本 handoff → push origin master。