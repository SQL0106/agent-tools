#!/bin/sh
# install.sh backup-conflict regression: all tests run in a fake HOME (temp dir), never touching real
# ~/.local/bin or ~/.config/opencode/skills.
# Covers: first install / second install same day (already consistent, no-op) / existing same-named dir in backup dir +
# broken symlink target / regular file target / target is itself a directory / --dry-run shows final directory /
# --check rc=0.
set -u

SRC=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d "${TMPDIR:-/tmp}/agent-tools-install-test.XXXXXX") || exit 1
cleanup() { [ -n "${TMP:-}" ] && [ -d "$TMP" ] && rm -rf "$TMP"; }
trap cleanup EXIT HUP INT TERM

# Fake HOME, and clear inherited variables that could pollute install targets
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

# ---- 0) Empty HOME: --check must report inconsistency ----
rc=$(run --check)
[ "$rc" -eq 1 ] && ok "empty HOME --check rc=1" || bad "empty HOME --check expected rc=1, got $rc"

# ---- 1) First install: all symlinks point to the repo ----
rc=$(run)
[ "$rc" -eq 0 ] && ok "first install rc=0" || bad "first install rc=$rc: $(cat "$TMP/out")"
ntool=0
for f in "$SRC"/bin/*; do
    [ -f "$f" ] || continue
    t=${f##*/}
    case $t in *.bak|*.bak-*|*~|__pycache__) continue ;; esac
    ntool=$((ntool + 1))
    got=$(readlink "$BIN/$t" 2>/dev/null || true)
    [ "$got" = "$f" ] && ok "first install $t -> bin/$t" || bad "first install $t points to $got"
done
got=$(readlink "$SKILLS/session-search" 2>/dev/null || true)
[ "$got" = "$SRC/skills/session-search" ] && ok "first install skill symlink" || bad "first install skill points to $got"

# ---- 2) Second install same day: already consistent, must be a no-op with no backup ----
rc=$(run)
[ "$rc" -eq 0 ] && ok "second install rc=0" || bad "second install rc=$rc"
if grep -q 'backup:' "$TMP/out"; then
    bad "second install created a backup: $(grep 'backup:' "$TMP/out")"
else
    ok "second install performed no backup"
fi
[ "$(find "$BIN" "$SKILLS" -maxdepth 1 -name '.bak-agent-tools-*' | wc -l)" -eq 0 ] \
    && ok "second install created no backup directory" || bad "second install created a backup directory"

# ---- 3) Same-named dir already in backup dir + broken symlink target: must rc=0 without overwriting ----
base=$SKILLS/.bak-agent-tools-$STAMP
mkdir -p "$base/session-search"
echo KEEP-DIR > "$base/session-search/KEEP"
rm -f "$SKILLS/session-search"
ln -s "$TMP/does-not-exist" "$SKILLS/session-search"   # broken symlink

rc=$(run --dry-run)
[ "$rc" -eq 0 ] && ok "dry-run rc=0" || bad "dry-run rc=$rc"
if grep -qF -- "-> $base-2/" "$TMP/out"; then
    ok "dry-run shows unique backup directory $base-2"
else
    bad "dry-run did not show unique backup directory: $(cat "$TMP/out")"
fi
[ -L "$SKILLS/session-search" ] && [ ! -e "$SKILLS/session-search" ] \
    && ok "dry-run did not modify target" || bad "dry-run modified target"

rc=$(run)
[ "$rc" -eq 0 ] && ok "same-named dir conflict + broken symlink: rc=0" || bad "same-named dir conflict rc=$rc: $(cat "$TMP/out")"
got=$(readlink "$SKILLS/session-search" 2>/dev/null || true)
[ "$got" = "$SRC/skills/session-search" ] && ok "new symlink correct after conflict" || bad "symlink after conflict points to $got"
[ -f "$base/session-search/KEEP" ] && ok "old backup directory content still present" || bad "old backup directory was corrupted"
bak=$(ls -d "$base"-* 2>/dev/null | head -1)
[ -n "$bak" ] && [ -L "$bak/session-search" ] \
    && ok "broken symlink backed up to unique directory $(basename "$bak")" || bad "broken symlink backup not found in unique directory"

# ---- 4) Target is a regular file: backed up into today's directory ----
rm -f "$BIN/session-search"
echo OLD-FILE > "$BIN/session-search"
rc=$(run)
[ "$rc" -eq 0 ] && ok "regular file replacement rc=0" || bad "regular file replacement rc=$rc: $(cat "$TMP/out")"
got=$(readlink "$BIN/session-search" 2>/dev/null || true)
[ "$got" = "$SRC/bin/session-search" ] && ok "symlink correct after regular file replacement" || bad "after regular file replacement points to $got"
[ -f "$BIN/.bak-agent-tools-$STAMP/session-search" ] \
    && [ "$(cat "$BIN/.bak-agent-tools-$STAMP/session-search")" = OLD-FILE ] \
    && ok "old regular file backed up with content intact" || bad "old regular file not backed up as expected"

# ---- 5) Target is itself a directory: move into backup dir, never delete ----
rm -f "$BIN/rshc"
mkdir -p "$BIN/rshc"
echo KEEP-DST > "$BIN/rshc/KEEP"
rc=$(run)
[ "$rc" -eq 0 ] && ok "directory target rc=0" || bad "directory target rc=$rc: $(cat "$TMP/out")"
got=$(readlink "$BIN/rshc" 2>/dev/null || true)
[ "$got" = "$SRC/bin/rshc" ] && ok "symlink correct when target is a directory" || bad "when target is a directory points to $got"
[ -f "$BIN/.bak-agent-tools-$STAMP/rshc/KEEP" ] \
    && ok "old directory fully moved into backup, not deleted" || bad "old directory content lost"

# ---- 6) Final --check consistent ----
rc=$(run --check)
[ "$rc" -eq 0 ] && ok "final --check rc=0" || bad "final --check rc=$rc: $(cat "$TMP/out")"

printf '\n%s items, fail=%s\n' "$n" "$fail"
exit "$fail"