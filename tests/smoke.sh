#!/bin/sh
# agent-tools 冒烟测试：语法检查 + 每个入口 --help + 两个只读自检。
# 不联网、不改任何配置；sudo-run --check 只做诊断。
set -u

SRC=$(cd "$(dirname "$0")/.." && pwd)
BIN=${AGENT_TOOLS_BIN:-$HOME/.local/bin}
fail=0
ok()   { printf 'ok   %s\n' "$*"; }
bad()  { printf 'FAIL %s\n' "$*"; fail=1; }

# 语法
for f in "$SRC"/bin/*; do
    [ -f "$f" ] || continue
    n=${f##*/}
    case $n in *.bak*|*~) continue ;; esac
    case $(head -1 "$f") in
        *python*) python3 -m py_compile "$f" >/dev/null 2>&1 && ok "py $n" || bad "py $n" ;;
        *bash*)   bash -n "$f" 2>/dev/null && ok "bash $n" || bad "bash $n" ;;
        *)        sh -n "$f" 2>/dev/null && ok "sh $n" || bad "sh $n" ;;
    esac
done

# 入口 --help（不安全支持 --help 的用等价安全用法）
for t in rsh rshc wsh sess ssh-unlock sudo-run session-search och mcpctl oc-update oc-pair module-new net-verify; do
    out=$("$BIN/$t" --help 2>&1); rc=$?
    first=$(printf '%s' "$out" | sed -n '1p')
    [ "$rc" -eq 0 ] && [ -n "$first" ] && ok "$t --help: $first" || bad "$t --help rc=$rc first=$first"
done

# 只读自检
"$BIN/session-search" list --limit 1 >/dev/null 2>&1 && ok "session-search list" || bad "session-search list"
# sudo-run --check 允许 rc≠0（无口令来源时），但只应输出结构化状态，不得含口令值
out=$("$BIN/sudo-run" --check 2>&1); rc=$?
ok "sudo-run --check (rc=$rc)"
bad_state=$(printf '%s\n' "$out" | sed -n 's/^SUDO_PASS *: *//p' | grep -vE '^(已设置（env）|未设置)$')
[ -z "$bad_state" ] && ok "sudo-run 未打印口令值" || bad "sudo-run 输出含未预期值: $bad_state"

# module-new：唯一来源 = ~/projects/lsp-module-template
out=$(MODULE_NEW_TEMPLATE=/nonexistent "$BIN/module-new" "${TMPDIR:-/tmp}/mn-nope" --name X 2>&1); rc=$?
[ "$rc" -eq 2 ] && printf '%s' "$out" | grep -q 'gh repo clone SQL0106/lsp-module-template' \
    && ok "module-new 缺模板 rc=2 + 克隆提示" || bad "module-new 缺模板 rc=$rc/提示缺失"
if [ -d "$HOME/projects/lsp-module-template" ]; then
    p=$(mktemp -d "${TMPDIR:-/tmp}/mn-smoke.XXXXXX") || p=""
    if [ -n "$p" ] && "$BIN/module-new" "$p/gen" --name "Smoke Hook" --package com.smoke.hook >/dev/null 2>&1 \
        && [ "$(tr -d '[:space:]' < "$p/gen/module/META-INF/xposed/java_init.list")" = "com.smoke.hook.HookEntry" ] \
        && grep -q '^autoHotReload=true' "$p/gen/module/META-INF/xposed/module.prop" \
        && grep -q 'OUT="smoke-hook-' "$p/gen/build.sh" \
        && [ "$(ls "$p/gen/.github/workflows"/*.yml 2>/dev/null | wc -l)" -eq 3 ] \
        && ! grep -rqF 'com.example.lspmodule' "$p/gen"; then
        ok "module-new 生成骨架（模板在）"
    else
        bad "module-new 生成骨架（模板在）"
    fi
    [ -n "$p" ] && rm -rf "$p"
fi

# install.sh 备份冲突回归（假 HOME，不碰真实目录）
if "$SRC/tests/install-backup.sh"; then
    ok "install.sh 备份冲突回归"
else
    bad "install.sh 备份冲突回归"
fi

exit "$fail"