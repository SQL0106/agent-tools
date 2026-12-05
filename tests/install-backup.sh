#!/bin/sh
# install.sh 备份冲突回归：全部在假 HOME（临时目录）里跑，绝不碰真实
# ~/.local/bin 或 ~/.config/opencode/skills。
# 覆盖：首次安装 / 同日第二次（已一致，无动作）/ 备份目录里已有同名目录 +
# 目标为断链 symlink / 普通文件 / 目标本身是目录 / --dry-run 显示最终目录 /
# --check rc=0。
set -u

SRC=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d "${TMPDIR:-/tmp}/agent-tools-install-test.XXXXXX") || exit 1
cleanup() { [ -n "${TMP:-}" ] && [ -d "$TMP" ] && rm -rf "$TMP"; }
trap cleanup EXIT HUP INT TERM

# 假 HOME，且清掉可能污染安装目标的继承变量
unset AGENT_TOOLS_BIN AGENT_TOOLS_SKILL SSHKIT_BIN
HOME=$TMP/home
export HOME
BIN=$HOME/.local/bin
SKILLS=$HOME/.config/opencode/skills
mkdir -p "$BIN" "$SKILLS"
STAMP=$(date +%Y%m%d)

fail=0
n=0
ok()  { n=$((n + 1)); printf 'ok   %s\n' "$*"; }
bad() { n=$((n + 1)); fail=1; printf 'FAIL %s\n' "$*"; }

run() { sh "$SRC/install.sh" "$@" >"$TMP/out" 2>&1; echo $?; }

# ---- 0) 空 HOME：--check 应报不一致 ----
rc=$(run --check)
[ "$rc" -eq 1 ] && ok "空 HOME --check rc=1" || bad "空 HOME --check 期望 rc=1，实得 $rc"

# ---- 1) 首次安装：全部 symlink 指向仓库 ----
rc=$(run)
[ "$rc" -eq 0 ] && ok "首次安装 rc=0" || bad "首次安装 rc=$rc: $(cat "$TMP/out")"
ntool=0
for f in "$SRC"/bin/*; do
    [ -f "$f" ] || continue
    t=${f##*/}
    case $t in *.bak|*.bak-*|*~|__pycache__) continue ;; esac
    ntool=$((ntool + 1))
    got=$(readlink "$BIN/$t" 2>/dev/null || true)
    [ "$got" = "$f" ] && ok "首次安装 $t -> bin/$t" || bad "首次安装 $t 指向 $got"
done
got=$(readlink "$SKILLS/session-search" 2>/dev/null || true)
[ "$got" = "$SRC/skills/session-search" ] && ok "首次安装 skill symlink" || bad "首次安装 skill 指向 $got"

# ---- 2) 同日第二次：已一致，必须无动作、无备份 ----
rc=$(run)
[ "$rc" -eq 0 ] && ok "第二次安装 rc=0" || bad "第二次安装 rc=$rc"
if grep -q '备份:' "$TMP/out"; then
    bad "第二次安装产生了备份: $(grep '备份:' "$TMP/out")"
else
    ok "第二次安装无备份动作"
fi
[ "$(find "$BIN" "$SKILLS" -maxdepth 1 -name '.bak-agent-tools-*' | wc -l)" -eq 0 ] \
    && ok "第二次安装未产生备份目录" || bad "第二次安装产生了备份目录"

# ---- 3) 备份目录里已有同名目录 + 目标为断链：必须 rc=0 且不覆盖 ----
base=$SKILLS/.bak-agent-tools-$STAMP
mkdir -p "$base/session-search"
echo KEEP-DIR > "$base/session-search/KEEP"
rm -f "$SKILLS/session-search"
ln -s "$TMP/does-not-exist" "$SKILLS/session-search"   # 断链

rc=$(run --dry-run)
[ "$rc" -eq 0 ] && ok "dry-run rc=0" || bad "dry-run rc=$rc"
if grep -qF -- "-> $base-2/" "$TMP/out"; then
    ok "dry-run 显示唯一备份目录 $base-2"
else
    bad "dry-run 未显示唯一备份目录: $(cat "$TMP/out")"
fi
[ -L "$SKILLS/session-search" ] && [ ! -e "$SKILLS/session-search" ] \
    && ok "dry-run 未改动目标" || bad "dry-run 改动了目标"

rc=$(run)
[ "$rc" -eq 0 ] && ok "同名目录冲突 + 断链：rc=0" || bad "同名目录冲突 rc=$rc: $(cat "$TMP/out")"
got=$(readlink "$SKILLS/session-search" 2>/dev/null || true)
[ "$got" = "$SRC/skills/session-search" ] && ok "冲突后新 symlink 正确" || bad "冲突后 symlink 指向 $got"
[ -f "$base/session-search/KEEP" ] && ok "旧备份目录里的内容仍在" || bad "旧备份目录被破坏"
bak=$(ls -d "$base"-* 2>/dev/null | head -1)
[ -n "$bak" ] && [ -L "$bak/session-search" ] \
    && ok "断链被备份到唯一目录 $(basename "$bak")" || bad "未在唯一目录找到断链备份"

# ---- 4) 目标为普通文件：备份到当天目录 ----
rm -f "$BIN/session-search"
echo OLD-FILE > "$BIN/session-search"
rc=$(run)
[ "$rc" -eq 0 ] && ok "普通文件替换 rc=0" || bad "普通文件替换 rc=$rc: $(cat "$TMP/out")"
got=$(readlink "$BIN/session-search" 2>/dev/null || true)
[ "$got" = "$SRC/bin/session-search" ] && ok "普通文件替换后 symlink 正确" || bad "普通文件替换后指向 $got"
[ -f "$BIN/.bak-agent-tools-$STAMP/session-search" ] \
    && [ "$(cat "$BIN/.bak-agent-tools-$STAMP/session-search")" = OLD-FILE ] \
    && ok "旧普通文件已备份且内容完整" || bad "旧普通文件未按预期备份"

# ---- 5) 目标本身是目录：移入备份目录，不得删除 ----
rm -f "$BIN/rshc"
mkdir -p "$BIN/rshc"
echo KEEP-DST > "$BIN/rshc/KEEP"
rc=$(run)
[ "$rc" -eq 0 ] && ok "目标为目录 rc=0" || bad "目标为目录 rc=$rc: $(cat "$TMP/out")"
got=$(readlink "$BIN/rshc" 2>/dev/null || true)
[ "$got" = "$SRC/bin/rshc" ] && ok "目标为目录时 symlink 正确" || bad "目标为目录时指向 $got"
[ -f "$BIN/.bak-agent-tools-$STAMP/rshc/KEEP" ] \
    && ok "旧目录被完整移入备份，未删除" || bad "旧目录内容丢失"

# ---- 6) 最终 --check 一致 ----
rc=$(run --check)
[ "$rc" -eq 0 ] && ok "最终 --check rc=0" || bad "最终 --check rc=$rc: $(cat "$TMP/out")"

printf '\n%s 项，fail=%s\n' "$n" "$fail"
exit "$fail"