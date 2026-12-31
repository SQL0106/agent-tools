# handoff: work-judgment-prompt

## 目标
按 `rules/shared/agents-docs/general.md`「提示词与规则写作」规范，把针对反复犯错的通用工作判据写进共享提示词入口 `rules/shared/AGENTS.md` 第 11 条；不含具体项目/工具名/日期/事故史/实例。

## 改动
- `rules/shared/AGENTS.md`：在 10 后新增 `11. **通用工作判据**`，含四条：
  1. 状态断言（已装/已改/一致/旧）只以用户实际生效路径的实测证据为准，不拿工具自检或自产报告替代；
  2. 对象/范围/上游/指代不明时先查本机事实与近期记录，再复述确认，不凭常识猜；
  3. 用户否定当前方向或重复同一抱怨 = 停手信号：立即停下复述新理解并核对证据，不延续原动作；范围变了另开新包，同包只收纠偏、不塞新要求；
  4. 派发前列清交付物与文件所有权；目标未确认不派包、不碰远端。
- 未改其他文件。

## 证据
- `bash tests/smoke.sh`：exit=0，40 items, fail=0，全部回归通过。
- `./install.sh --rules --check`：exit=0，`result: everything is consistent`。
- `git diff`：仅 `rules/shared/AGENTS.md` 新增第 11 条一段。

## 未决
无。

## 下一步
commit + push origin master（仅提交 `rules/shared/AGENTS.md` 与本 handoff）。