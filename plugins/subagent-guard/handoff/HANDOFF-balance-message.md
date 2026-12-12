# HANDOFF — balance-message（余额类失败引导改为「同账号原地重试」）

日期：2026-12-12 · 包类型：新包 · 状态：完成（测试全过）

## 目标
让 subagent-guard 的拦截提示/系统提醒与今天定下的规则一致：provider/余额类报错先判断主代理与子代理是否同 provider 同账号；同账号且主代理仍能回话＝瞬时错误，原地重试同一 session/模型，不换 provider/model、不降并行、不接手。删除「deepseek 余额不足 → 反向换 opencode 模型」这类与同账号重试冲突的表述。

## 改动文件
1. `guard.js`
   - 第 26–31 行顶部注释：原「余额/鉴权失败 arm 后应 switch provider/model」改为「arm 是为了让模型先分类；同账号余额/鉴权错误应原地重试同一 session/模型，只有跨 provider、撞日限额或用户确认额度耗尽才换」。
   - 第 251–260 行 `CORRECT_NEXT_STEP` 重写（新全文见下），删除 `deepseek/deepseek-flash`、`opencode/*-free` 互切示例。
2. `selftest.js`
   - 第 90–93 行（S1）：删除对 `/deepseek\/deepseek-flash/`、`/opencode\/\*-free/` 的断言，新增「拦截消息不得包含旧短语 `deepseek 余额不足或不可用时反向改用`」。
   - 第 217–230 行：用例改名 `balance/auth failures also arm (same-account retry, do not switch provider)`；新增断言拦截消息含 `同账号`、`原地`、`不换 provider`，且不含旧短语。
   - 第 318–337 行（system reminder 用例）：同样把 provider 名断言换成 `同账号`、`原地` + 旧短语缺席断言。
3. `integration.js`：未改（不依赖提示文案，实跑通过）。

## 新 `CORRECT_NEXT_STEP` 全文
> 正确下一步：先按失败原因分。额度/余额类：先确认主代理自身 provider 与子代理是否同账号；同账号且主代理仍能正常回话＝瞬时错误，原地续跑同一 sessionID/模型重试，不换 provider、不降并行、不接手；只有跨 provider、撞日限额或用户确认额度耗尽才换模型或等额度。429/限流：按退避重试；指令被误解：修改 prompt 后重派；工具或环境报错：换方法。按任务实际需要决定派几个子代理（可以并行），续跑同一 sessionID 或新派一个都可以。

## grep 结果（旧文案排查）
命令：`grep -n "换一个 provider|余额不足|deepseek 余额|switch provider|deepseek/deepseek-flash|opencode/\*-free"`（插件目录）

- `guard.js`：已无旧引导（0 处）。
- `selftest.js`：仅剩三处**负向断言**（第 93/229/331 行），用于确保旧短语不再出现。
- `handoff/HANDOFF-subagent-guard.md`：仍含旧文案（第 43/76/105/116/117 行）。该文件是上一包的历史记录，未改；不影响运行时代码。
- 其它文件（`index.js`、`integration.js`、`package.json`）：无旧文案。

## 测试结果
```
$ npm test   （即 node selftest.js）
...
PASS S1 error result arms; shell/read/execute/edit blocked
PASS S3 a second failure keeps the lock and counts as failure 2
PASS balance/auth failures also arm (same-account retry, do not switch provider)
PASS system reminder lists fail count, guidance and exemption phrases
PASS malformed events fail open
26/26 passed

$ node --check guard.js && node --check selftest.js && node --check integration.js
SYNTAX OK

$ node integration.js
INTEGRATION OK
```

## 未决 / 注意
- 当前运行中的 opencode 会话已加载旧版插件代码；**需重载 opencode（或重启进程）后新提示才生效**。未重启、未杀进程。
- 插件目录不是 git 仓库，无 commit/push；改动直接落盘。若需要版本控制需另行决定。
- 历史 handoff `HANDOFF-subagent-guard.md` 保留旧文案作为当时记录；如需完全统一可另开小包修订（非必要）。
