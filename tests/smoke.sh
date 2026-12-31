#!/bin/sh
# agent-tools smoke test: syntax checks + --help for every entry point + two read-only self-checks.
# No network, no configuration changes; sudo-run --check is diagnostics only.
set -u

SRC=$(cd "$(dirname "$0")/.." && pwd)
BIN=${AGENT_TOOLS_BIN:-$HOME/.local/bin}
fail=0
ok()   { printf 'ok   %s\n' "$*"; }
bad()  { printf 'FAIL %s\n' "$*"; fail=1; }

# syntax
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

# --help for every entry (safe equivalent usage where --help is unsupported)
for t in rsh rshc wsh sess ssh-unlock sudo-run session-search och mcpctl oc-update dsh-update oc-pair module-new dsh-pair net-verify sync-obsidian; do
    out=$("$BIN/$t" --help 2>&1); rc=$?
    first=$(printf '%s' "$out" | sed -n '1p')
    [ "$rc" -eq 0 ] && [ -n "$first" ] && ok "$t --help: $first" || bad "$t --help rc=$rc first=$first"
done

# read-only self-checks
"$BIN/session-search" list --limit 1 >/dev/null 2>&1 && ok "session-search list" || bad "session-search list"
# sudo-run --check may return rc!=0 (no password source), but must emit structured status only, never the value
out=$("$BIN/sudo-run" --check 2>&1); rc=$?
ok "sudo-run --check (rc=$rc)"
bad_state=$(printf '%s\n' "$out" | sed -n 's/^SUDO_PASS *: *//p' | grep -vE '^(set \(env\)|not set)$')
[ -z "$bad_state" ] && ok "sudo-run does not print the password value" || bad "sudo-run printed unexpected value: $bad_state"

# module-new: single source = ~/projects/lsp-module-template
out=$(MODULE_NEW_TEMPLATE=/nonexistent "$BIN/module-new" "${TMPDIR:-/tmp}/mn-nope" --name X 2>&1); rc=$?
[ "$rc" -eq 2 ] && printf '%s' "$out" | grep -q 'gh repo clone SQL0106/lsp-module-template' \
    && ok "module-new missing template: rc=2 + clone hint" || bad "module-new missing template rc=$rc/hint missing"
if [ -d "$HOME/projects/lsp-module-template" ]; then
    p=$(mktemp -d "${TMPDIR:-/tmp}/mn-smoke.XXXXXX") || p=""
    if [ -n "$p" ] && "$BIN/module-new" "$p/gen" --name "Smoke Hook" --package com.smoke.hook >/dev/null 2>&1 \
        && [ "$(tr -d '[:space:]' < "$p/gen/module/META-INF/xposed/java_init.list")" = "com.smoke.hook.HookEntry" ] \
        && grep -q '^autoHotReload=true' "$p/gen/module/META-INF/xposed/module.prop" \
        && grep -q 'OUT="smoke-hook-' "$p/gen/build.sh" \
        && [ "$(ls "$p/gen/.github/workflows"/*.yml 2>/dev/null | wc -l)" -eq 3 ] \
        && ! grep -rqF 'com.example.lspmodule' "$p/gen"; then
        ok "module-new generates skeleton (template present)"
    else
        bad "module-new generates skeleton (template present)"
    fi
    [ -n "$p" ] && rm -rf "$p"
fi

# install.sh backup-conflict regression (fake HOME; never touches real directories)
if "$SRC/tests/install-backup.sh"; then
    ok "install.sh backup-conflict regression"
else
    bad "install.sh backup-conflict regression"
fi

# oc-pair regression (PATH stubs only; no real service calls or network)
out=$("$SRC/tests/oc-pair.sh" 2>&1); rc=$?
if [ "$rc" -eq 0 ]; then
    ok "oc-pair regression (help/conflicts/proxy/timeout/links)"
else
    bad "oc-pair regression rc=$rc"
    printf '%s\n' "$out"
fi

# oc-update regression (PATH stubs only; no network or real installs)
out=$("$SRC/tests/oc-update.sh" 2>&1); rc=$?
if [ "$rc" -eq 0 ]; then
    ok "oc-update regression (help/hold/unhold/npm/backup/exit codes)"
else
    bad "oc-update regression rc=$rc"
    printf '%s\n' "$out"
fi

# sudo-run regression (fake HOME + stub sudo only; no real password file)
out=$("$SRC/tests/sudo-run.sh" 2>&1); rc=$?
if [ "$rc" -eq 0 ]; then
    ok "sudo-run regression (env/askpass/file/exec/check)"
else
    bad "sudo-run regression rc=$rc"
    printf '%s\n' "$out"
fi

# dsh-update regression (PATH stubs only; no network or real installs)
out=$("$SRC/tests/dsh-update.sh" 2>&1); rc=$?
if [ "$rc" -eq 0 ]; then
    ok "dsh-update regression (help/hold/unhold/stale-dirs/exit codes)"
else
    bad "dsh-update regression rc=$rc"
    printf '%s\n' "$out"
fi

# dsh-pair regression (PATH stubs only; no real service calls or network)
out=$("$SRC/tests/dsh-pair.sh" 2>&1); rc=$?
if [ "$rc" -eq 0 ]; then
    ok "dsh-pair regression (help/conflicts/proxy/timeout/links)"
else
    bad "dsh-pair regression rc=$rc"
    printf '%s\n' "$out"
fi

# sync-obsidian regression (temp repos + local bare remote only; no network/real vault)
out=$("$SRC/tests/sync-obsidian.sh" "$SRC/bin/sync-obsidian" 2>&1); rc=$?
if [ "$rc" -eq 0 ]; then
    ok "sync-obsidian regression (127 assertions)"
else
    bad "sync-obsidian regression rc=$rc"
    printf '%s\n' "$out"
fi

exit "$fail"