# HANDOFF: rules-self-fix（完成）

## 目标
在共享规则 `rules/shared/agents-docs/general.md` 加入通用行为判据：改动前先定位对象并用证据核对；自己判断失误被指出时修根因、改通用规则/提示词而非无关工具脚本，不写特例。

## 最终改动
- `~/agent-tools/rules/shared/agents-docs/general.md`（「不确定性与对外行为」节新增两条）：
  - **改动前先定位对象并用证据核对**：把用户的请求/抱怨还原为实际场景与对象（用户可见的命令入口、alias/配置、实现文件、数据），以现有配置/仓库/文件证据确认指代；重命名、移动、删除等结构性改动必须确认目标就是该文件，指代不清或证据对不上先问，不按字面关键词直接动手。
  - **修根因不写特例**：自己的判断失误被指出时，改产生该判断的通用规则/提示词，不改无关工具/脚本，也不为个别案例追加特例条款。
- 已确认 `general.md` 无旧 `.sh`/alias 特例规则及「用户指出 agent 行为问题就改规则」补丁残留（旧改动此前已恢复、未提交；本次文件仅含上述两条新增通用条目）。
- `~/agent-tools/handoff/HANDOFF-rules-self-fix.md`（本文件，原地净改）。
- 其他文件未动（含 memsync 脚本、shell rc）。

## 验证证据
- `readlink -f ~/.config/opencode/agents-docs/general.md` → `/home/SQL916/agent-tools/rules/shared/agents-docs/general.md`；`grep` 确认新条目位于第 11–12 行，且无 `.sh` 特例/旧补丁残留。
- `cd ~/agent-tools && ./install.sh --rules --check` → `result: everything is consistent`。
- `bash ~/agent-tools/tests/smoke.sh` → `41 items, fail=0`，各回归 ok，退出码 `rc=0`。
- 提交/推送状态见文末「交付记录」。

## 未决
- 无（本包范围内）。

## 需求变更
- 用户否定了初版 `.sh`/alias 特例规则及配套补丁（原话：「这是什么雷霆规则？你能不能想到到底是什么更根源的原因？」），要求改为更根源的通用判据；随后纠正「他只加了没有删。」，要求确认并删除所有旧特例残留、条款不残留「后缀」字眼、handoff 原地净改。已按最终要求落地。

## 上下文评估
- 本包改动小、验证快，无需压缩；上下文健康。

## 来源标注
- 【用户原话】见上「需求变更」引用。
- 【子代理/文件实测】命令输出与 git 状态为本会话实测。