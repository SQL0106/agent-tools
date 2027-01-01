# HANDOFF — dispatch-prompt-optimization

## 目标
优化共享规则层「派发 prompt」规范，补充调研/取证类子代理的范围与收敛硬约束，防止超范围调查与报告用户未请求的旁支。
唯一改动文件：`rules/shared/agents-docs/subagents.md`（本 handoff 除外）。

## 需求来源标注
- 【用户原话】「优化提示词」
- 【主会话初读/推断（非用户原话，可能出错）】背景：调研类派发缺唯一问题/范围边界/收敛判据，子代理在已得出结论后继续扩大调查，报告追加了用户未问的旁支（如「1DM+ 具体是怎么被设为默认下载器的」），用户质问未让其查此。
- 【子代理实测】见下方证据。

## 改动
在 `rules/shared/agents-docs/subagents.md`「派发 prompt 优化」小节内：
1. 新增一条列表项：调研/取证类任务顶部硬约束必须写清唯一要回答的问题与验收标准，并附固定段。
2. 新增「调研/取证类任务派发 prompt 固定段」（`## 调研范围（强制）`），覆盖：
   - 唯一目标问题 + 验收标准；
   - 只查/只写与目标直接相关的事实与证据，范围外问题、猜测、旁支不查、不写进 handoff 与回信；
   - 禁止把「可能相关方向」列成开放式调查清单兜底；
   - 收敛：能以证据回答即停手交付，不为「完整」继续扩大取证；收到「过度调查/收敛/够了」立即用已有证据收口；
   - 用户纠正范围时以最新问题为准，旧方向仅作背景、不再追查；
   - handoff/回信只写目标问题、已验证证据、结论、直接影响该结论的未决；不追加用户没问的未验证项或机制猜想。
3. 按 `general.md`「提示词与规则写作」规范：只写当前判据/动作/验收，无日期、无事故编年史、无具体实例、无辩解；未改动其他文件与既有历史条目。

## 证据（命令 + 结果）
- `bash tests/smoke.sh` → `SMOKE_RC=0`（41 items fail=0；全部回归通过）
- `./install.sh --rules --check` → `RULES_RC=0`（`result: everything is consistent`，symlink 均 up to date）
- `git status --short` → 仅 ` M rules/shared/agents-docs/subagents.md`（提交前）；提交后仅含本 handoff 与规则文件

## 未决
- 无。

## 下一步
- 主会话验收本 handoff 与 git commit；其余机器按共享规则层 `git pull` + `./install.sh --rules --check` 同步。

## 上下文评估
- 单文件短改动 + 一轮验证，无需 compress；无需换代理。