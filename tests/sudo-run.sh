#!/usr/bin/env bash
# sudo-run regression tests using fake HOME and a sudo stub only.
# No real password file is read, no real sudo is invoked, fixture secret is fake.
set -u

SRC=$(cd "$(dirname "$0")/.." && pwd)
TARGET=${SUDO_RUN_BIN:-$SRC/bin/sudo-run}
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/sudo-run-test.XXXXXX")
trap 'rm -rf "$ROOT"' EXIT

ORIG_PATH=$PATH
STUB="$ROOT/stub"
LOG="$ROOT/sudo.log"
SECRET="FAKE_SECRET_VALUE_abc123"
mkdir -p "$STUB"
unset SUDO_PASS SUDO_ASKPASS

fail=0
ok()  { printf 'ok   %s\n' "$*"; }
bad() { printf 'FAIL %s\n' "$*"; fail=1; }

cat > "$STUB/sudo" <<'STUB'
#!/usr/bin/env bash
mode=none
while [ $# -gt 0 ]; do
    case $1 in
        -A) mode=A; shift ;;
        -S) mode=S; shift ;;
        -n) mode=n; shift ;;
        -p) shift 2 ;;
        --) shift; break ;;
        *) break ;;
    esac
done
envstate=absent
[ "${SUDO_PASS+set}" = set ] && envstate=present
stdinlen=none
if [ "$mode" = S ] && [ "${STUB_SKIP_STDIN:-0}" != 1 ]; then
    IFS= read -r line || true
    stdinlen=${#line}
fi
{
    printf 'MODE=%s PID=%s ENV_SUDO_PASS=%s STDIN_LEN=%s ARGC=%s' \
        "$mode" "$$" "$envstate" "$stdinlen" "$#"
    i=0
    for a in "$@"; do
        printf ' ARG%d=<%s>' "$i" "$a"
        i=$((i + 1))
    done
    printf '\n'
} >> "${SUDO_LOG:-/dev/null}"
if [ "${STUB_SKIP_STDIN:-0}" = 1 ]; then
    [ "${STUB_CLOSE_STDIN:-0}" = 1 ] && exec 0<&-
    [ -n "${STUB_SLEEP:-}" ] && sleep "$STUB_SLEEP"
    exit "${STUB_RC:-0}"
fi
[ -n "${STUB_SLEEP:-}" ] && sleep "$STUB_SLEEP"
if [ -n "${STUB_UID:-}" ] && [ "${1:-}" = id ] && [ "${2:-}" = -u ] && [ $# -eq 2 ]; then
    printf '%s\n' "$STUB_UID"
    exit 0
fi
if [ -n "${STUB_RC:-}" ]; then
    exit "$STUB_RC"
fi
exec "$@"
STUB
chmod 755 "$STUB/sudo"

new_home() {
    H="$ROOT/home-$1"
    rm -rf "$H"
    mkdir -p "$H/.config/opencode"
    : > "$LOG"
}

run_sr() {
    env -u SUDO_PASS -u SUDO_ASKPASS \
        HOME="$H" PATH="$STUB:$ORIG_PATH" SUDO_LOG="$LOG" "$TARGET" "$@"
}

# 1. F5: --check takes no command; usage and rc 2, no sudo invocation
new_home checkargs
out=$(run_sr --check bogus 2>&1); rc=$?
if [ "$rc" -eq 2 ] && printf '%s' "$out" | grep -q -- '--check takes no command' \
    && printf '%s' "$out" | grep -q '^Usage:' && [ ! -s "$LOG" ]; then
    ok "F5 --check extra operand rejected with usage and rc 2"
else
    bad "F5 --check extra rc=$rc"
    printf '%s\n' "$out"
fi

# 2. basic usage regressions
out=$("$TARGET" --help 2>&1); rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q '^Usage:'; then
    ok "help prints usage rc 0"
else
    bad "help rc=$rc"
fi
out=$("$TARGET" 2>&1); rc=$?
[ "$rc" -eq 2 ] && ok "no arguments rc 2" || bad "no arguments rc=$rc"
out=$("$TARGET" -n true 2>&1); rc=$?
[ "$rc" -eq 2 ] && ok "unknown option rc 2" || bad "unknown option rc=$rc"

# 3. F1: SUDO_PASS unset before sudo in S and A branches (secret never logged)
new_home f1s
out=$(env -u SUDO_ASKPASS HOME="$H" PATH="$STUB:$ORIG_PATH" SUDO_LOG="$LOG" \
    SUDO_PASS="$SECRET" "$TARGET" true 2>&1); rc=$?
if [ "$rc" -eq 0 ] && grep -q "MODE=S PID=.* ENV_SUDO_PASS=absent STDIN_LEN=${#SECRET} " "$LOG" \
    && ! grep -qF "$SECRET" "$LOG" && ! printf '%s' "$out" | grep -qF "$SECRET"; then
    ok "F1 S branch: SUDO_PASS unset in sudo env, secret absent from log/stdout"
else
    bad "F1 S branch rc=$rc log=$(cat "$LOG")"
fi

new_home f1a
mk_askpass() {
    printf '#!/bin/sh\nprintf "%%s\\n" unused\n' > "$H/askpass.sh"
    chmod 700 "$H/askpass.sh"
}
mk_askpass
out=$(env -u SUDO_PASS HOME="$H" PATH="$STUB:$ORIG_PATH" SUDO_LOG="$LOG" \
    SUDO_ASKPASS="$H/askpass.sh" SUDO_PASS="$SECRET" "$TARGET" true 2>&1); rc=$?
if [ "$rc" -eq 0 ] && grep -q 'MODE=A PID=.* ENV_SUDO_PASS=absent STDIN_LEN=none' "$LOG" \
    && ! grep -qF "$SECRET" "$LOG"; then
    ok "F1 A branch: SUDO_PASS unset in sudo env"
else
    bad "F1 A branch rc=$rc log=$(cat "$LOG")"
fi

# 4. F2: non-reading stub exits early -> wrapper must return sudo's rc (42), not 141
new_home f2
BIG=$(printf '%100000s' '' | tr ' ' a)
out=$(env -u SUDO_PASS -u SUDO_ASKPASS HOME="$H" PATH="$STUB:$ORIG_PATH" SUDO_LOG="$LOG" \
    SUDO_PASS="$BIG" STUB_SKIP_STDIN=1 STUB_CLOSE_STDIN=1 STUB_RC=42 \
    "$TARGET" true 2>&1); rc=$?
if [ "$rc" -eq 42 ] && grep -q 'MODE=S' "$LOG"; then
    ok "F2 early-exit sudo returns 42 (no pipefail SIGPIPE distortion)"
else
    bad "F2 rc=$rc (expected 42)"
fi

# 5. F3: exec -> wrapper PID equals sudo PID, rc/signal belong to sudo
new_home f3
env -u SUDO_PASS -u SUDO_ASKPASS HOME="$H" PATH="$STUB:$ORIG_PATH" SUDO_LOG="$LOG" \
    SUDO_PASS="$SECRET" STUB_SLEEP=0.3 STUB_RC=42 "$TARGET" true >/dev/null 2>&1 &
wpid=$!
wait "$wpid"; wrc=$?
stub_pid=$(sed -n 's/^MODE=S PID=\([0-9]*\) .*/\1/p' "$LOG" | head -1)
if [ "$wrc" -eq 42 ] && [ -n "$stub_pid" ] && [ "$stub_pid" = "$wpid" ]; then
    ok "F3 exec: wrapper PID == sudo PID and rc passes through"
else
    bad "F3 wrc=$wrc wrapper=$wpid stub=$stub_pid"
fi

# 6. F4: askpass must be a regular executable file
new_home f4dir
mkdir -p "$H/askdir" && chmod 700 "$H/askdir"
out=$(env -u SUDO_ASKPASS HOME="$H" PATH="$STUB:$ORIG_PATH" SUDO_LOG="$LOG" \
    SUDO_PASS="$SECRET" SUDO_ASKPASS="$H/askdir" "$TARGET" true 2>&1); rc=$?
grep -q 'MODE=S .*ENV_SUDO_PASS=absent' "$LOG" && [ "$rc" -eq 0 ] \
    && ok "F4 askpass directory ignored, falls back to SUDO_PASS" \
    || bad "F4 askdir rc=$rc log=$(cat "$LOG")"

new_home f4noexec
printf '#!/bin/sh\nexit 0\n' > "$H/askpass.sh"; chmod 600 "$H/askpass.sh"
out=$(env -u SUDO_ASKPASS HOME="$H" PATH="$STUB:$ORIG_PATH" SUDO_LOG="$LOG" \
    SUDO_PASS="$SECRET" SUDO_ASKPASS="$H/askpass.sh" "$TARGET" true 2>&1); rc=$?
grep -q 'MODE=S' "$LOG" && [ "$rc" -eq 0 ] \
    && ok "F4 non-executable askpass ignored, falls back" \
    || bad "F4 askpass nonexec rc=$rc log=$(cat "$LOG")"

# 7. F6/F7: file state classification and non-blocking rejection
new_home f6missing
out=$(run_sr --check 2>&1); rc=$?
if printf '%s' "$out" | grep -q 'pass file.*(does not exist)' \
    && printf '%s' "$out" | grep -q 'SUDO_ASKPASS         : not set' \
    && ! printf '%s' "$out" | grep -q 'not readable' \
    && grep -q 'MODE=n PID=.* ENV_SUDO_PASS=absent' "$LOG"; then
    ok "F6 missing pass file reported 'does not exist' and falls back to -n"
else
    bad "F6 missing rc=$rc out=$out"
fi

new_home f6mode000
: > "$H/.config/opencode/sudo.pass"; chmod 000 "$H/.config/opencode/sudo.pass"
out=$(run_sr --check 2>&1); rc=$?
if printf '%s' "$out" | grep -q 'pass file.*exists, not readable' \
    && ! printf '%s' "$out" | grep -q '(missing)' \
    && printf '%s' "$out" | grep -q 'is not readable'; then
    ok "F6 unreadable file classified as not readable, not missing"
else
    bad "F6 mode000 rc=$rc out=$out"
fi

new_home f6symlink
printf '%s\n' "$SECRET" > "$H/real.pass"; chmod 600 "$H/real.pass"
ln -s "$H/real.pass" "$H/.config/opencode/sudo.pass"
out=$(run_sr --check 2>&1); rc=$?
if printf '%s' "$out" | grep -q 'pass file.*symlink, rejected' \
    && printf '%s' "$out" | grep -q 'is a symlink (rejected)' \
    && ! printf '%s' "$out" | grep -qF "$SECRET"; then
    ok "F6/F7 symlink rejected without reading"
else
    bad "F6 symlink rc=$rc out=$out"
fi
: > "$LOG"
out=$(run_sr true 2>&1); rc=$?
if [ "$rc" -eq 0 ] && grep -q 'MODE=n' "$LOG" && ! grep -q 'MODE=S' "$LOG"; then
    ok "F6 symlink falls back to -n"
else
    bad "F6 symlink fallback rc=$rc log=$(cat "$LOG")"
fi

new_home f7fifo
mkfifo "$H/.config/opencode/sudo.pass"; chmod 600 "$H/.config/opencode/sudo.pass"
out=$(timeout 2 env -u SUDO_PASS -u SUDO_ASKPASS HOME="$H" PATH="$STUB:$ORIG_PATH" SUDO_LOG="$LOG" \
    "$TARGET" --check 2>&1); rc=$?
if [ "$rc" -ne 124 ] && printf '%s' "$out" | grep -q 'pass file.*not a regular file, rejected'; then
    ok "F7 FIFO rejected without hanging in --check"
else
    bad "F7 FIFO --check rc=$rc out=$out"
fi
: > "$LOG"
out=$(timeout 2 env -u SUDO_PASS -u SUDO_ASKPASS HOME="$H" PATH="$STUB:$ORIG_PATH" SUDO_LOG="$LOG" \
    "$TARGET" true 2>&1); rc=$?
if [ "$rc" -ne 124 ] && grep -q 'MODE=n' "$LOG"; then
    ok "F7 FIFO rejected without hanging in run, falls back to -n"
else
    bad "F7 FIFO run rc=$rc log=$(cat "$LOG")"
fi

new_home f7dir
mkdir -p "$H/.config/opencode/sudo.pass"
out=$(timeout 2 env -u SUDO_PASS -u SUDO_ASKPASS HOME="$H" PATH="$STUB:$ORIG_PATH" SUDO_LOG="$LOG" \
    "$TARGET" --check 2>&1); rc=$?
if [ "$rc" -ne 124 ] && printf '%s' "$out" | grep -q 'not a regular file, rejected'; then
    ok "F7 directory at pass path rejected"
else
    bad "F7 directory rc=$rc out=$out"
fi

# 8. F8: keep 512-char limit, format/mode rules
new_home f8_512
S512=$(printf '%512s' '' | tr ' ' b)
printf '%s\n' "$S512" > "$H/.config/opencode/sudo.pass"; chmod 600 "$H/.config/opencode/sudo.pass"
out=$(run_sr true 2>&1); rc=$?
if [ "$rc" -eq 0 ] && grep -q 'MODE=S PID=.* STDIN_LEN=512 ' "$LOG"; then
    ok "F8 first line of 512 chars accepted"
else
    bad "F8 512 rc=$rc log=$(cat "$LOG")"
fi

new_home f8_513
S513=$(printf '%513s' '' | tr ' ' c)
printf '%s\n' "$S513" > "$H/.config/opencode/sudo.pass"; chmod 600 "$H/.config/opencode/sudo.pass"
out=$(run_sr --check 2>&1); rc=$?
if printf '%s' "$out" | grep -q 'too long (max 512 characters)' \
    && ! printf '%s' "$out" | grep -qF "$S513"; then
    ok "F8 513-char first line rejected with reason, no value printed"
else
    bad "F8 513 rc=$rc out=$out"
fi

new_home f8trail
printf '%s\n   \n\n' "$SECRET" > "$H/.config/opencode/sudo.pass"; chmod 600 "$H/.config/opencode/sudo.pass"
out=$(run_sr true 2>&1); rc=$?
[ "$rc" -eq 0 ] && grep -q 'MODE=S' "$LOG" \
    && ok "trailing blank/whitespace lines tolerated" \
    || bad "trailing blank rc=$rc log=$(cat "$LOG")"

new_home f8second
printf '%s\nsecond-content\n' "$SECRET" > "$H/.config/opencode/sudo.pass"; chmod 600 "$H/.config/opencode/sudo.pass"
out=$(run_sr --check 2>&1); rc=$?
if printf '%s' "$out" | grep -q 'more than one line of content' \
    && ! printf '%s' "$out" | grep -qF "$SECRET" \
    && ! grep -qF "$SECRET" "$LOG" && grep -q 'MODE=n' "$LOG"; then
    ok "second line with content rejected, no secret leak"
else
    bad "second line rc=$rc out=$out log=$(cat "$LOG")"
fi

new_home f8empty
printf '\n%s\n' "$SECRET" > "$H/.config/opencode/sudo.pass"; chmod 600 "$H/.config/opencode/sudo.pass"
out=$(run_sr --check 2>&1); rc=$?
if printf '%s' "$out" | grep -q 'first line of .* is empty' && grep -q 'MODE=n' "$LOG"; then
    ok "empty first line rejected"
else
    bad "empty first line rc=$rc out=$out"
fi

new_home f8mode644
printf '%s\n' "$SECRET" > "$H/.config/opencode/sudo.pass"; chmod 644 "$H/.config/opencode/sudo.pass"
out=$(run_sr --check 2>&1); rc=$?
if printf '%s' "$out" | grep -q 'mode of .* is 644, expected 600 or 400' && grep -q 'MODE=n' "$LOG"; then
    ok "mode 644 rejected"
else
    bad "mode 644 rc=$rc out=$out"
fi

new_home f8mode400
printf '%s\n' "$SECRET" > "$H/.config/opencode/sudo.pass"; chmod 400 "$H/.config/opencode/sudo.pass"
out=$(run_sr true 2>&1); rc=$?
[ "$rc" -eq 0 ] && grep -q 'MODE=S' "$LOG" \
    && ok "mode 400 accepted" \
    || bad "mode 400 rc=$rc log=$(cat "$LOG")"

# alternate path via SUDO_PASS_FILE is ignored (fixed path)
new_home f8fixed
printf '%s\n' "$SECRET" > "$H/alt.pass"; chmod 600 "$H/alt.pass"
out=$(env -u SUDO_PASS -u SUDO_ASKPASS HOME="$H" PATH="$STUB:$ORIG_PATH" SUDO_LOG="$LOG" \
    SUDO_PASS_FILE="$H/alt.pass" "$TARGET" true 2>&1); rc=$?
[ "$rc" -eq 0 ] && grep -q 'MODE=n' "$LOG" \
    && ok "SUDO_PASS_FILE cannot relocate fixed path" \
    || bad "fixed path rc=$rc log=$(cat "$LOG")"

# 9. F9: stdin caveat with password source; askpass preserves caller stdin
new_home f9s
printf '%s\n' "$SECRET" > "$H/.config/opencode/sudo.pass"; chmod 600 "$H/.config/opencode/sudo.pass"
out=$(printf 'caller-data\n' | env -u SUDO_PASS -u SUDO_ASKPASS HOME="$H" PATH="$STUB:$ORIG_PATH" SUDO_LOG="$LOG" \
    "$TARGET" cat 2>&1); rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ] && grep -q "MODE=S PID=.* STDIN_LEN=${#SECRET} " "$LOG"; then
    ok "F9 password source consumes stdin (command stdin empty)"
else
    bad "F9 S stdin rc=$rc out=[$out] log=$(cat "$LOG")"
fi

new_home f9a
mk_askpass
out=$(printf 'caller-data\n' | env -u SUDO_PASS HOME="$H" PATH="$STUB:$ORIG_PATH" SUDO_LOG="$LOG" \
    SUDO_ASKPASS="$H/askpass.sh" "$TARGET" cat 2>&1); rc=$?
if [ "$rc" -eq 0 ] && [ "$out" = "caller-data" ] && grep -q 'MODE=A' "$LOG"; then
    ok "F9 askpass branch preserves caller stdin"
else
    bad "F9 A stdin rc=$rc out=[$out] log=$(cat "$LOG")"
fi

# 10. F10: --check reports SUDO_ASKPASS state
new_home f10a
mk_askpass
out=$(env -u SUDO_PASS HOME="$H" PATH="$STUB:$ORIG_PATH" SUDO_LOG="$LOG" STUB_UID=0 \
    SUDO_ASKPASS="$H/askpass.sh" "$TARGET" --check 2>&1); rc=$?
if [ "$rc" -eq 0 ] \
    && printf '%s' "$out" | grep -q 'SUDO_ASKPASS         : executable regular file (preferred)' \
    && printf '%s' "$out" | grep -q 'pass source          : unavailable' \
    && printf '%s' "$out" | grep -q 'privilege test       : ok (uid=0)' \
    && grep -q 'MODE=A' "$LOG"; then
    ok "F10 --check reports executable askpass and succeeds via -A"
else
    bad "F10 askpass rc=$rc out=$out"
fi

new_home f10dir
mkdir -p "$H/askdir" && chmod 700 "$H/askdir"
out=$(env -u SUDO_ASKPASS HOME="$H" PATH="$STUB:$ORIG_PATH" SUDO_LOG="$LOG" STUB_UID=0 \
    SUDO_ASKPASS="$H/askdir" SUDO_PASS="$SECRET" "$TARGET" --check 2>&1); rc=$?
if [ "$rc" -eq 0 ] \
    && printf '%s' "$out" | grep -q 'SUDO_ASKPASS         : set but not an executable regular file (ignored)' \
    && printf '%s' "$out" | grep -q 'SUDO_PASS            : set (env)' \
    && printf '%s' "$out" | grep -q 'pass source          : usable' \
    && printf '%s' "$out" | grep -q 'privilege test       : ok (uid=0)' \
    && ! printf '%s' "$out" | grep -qF "$SECRET" \
    && grep -q 'MODE=S .*ENV_SUDO_PASS=absent' "$LOG"; then
    ok "F10 --check reports ignored askpass, uses env, never prints value"
else
    bad "F10 askdir rc=$rc out=$out"
fi

new_home f10fail
out=$(env -u SUDO_PASS -u SUDO_ASKPASS HOME="$H" PATH="$STUB:$ORIG_PATH" SUDO_LOG="$LOG" STUB_RC=7 \
    "$TARGET" --check 2>&1); rc=$?
if [ "$rc" -eq 1 ] && printf '%s' "$out" | grep -q 'privilege test       : failed (rc=7' \
    && printf '%s' "$out" | grep -q 'SUDO_ASKPASS         : not set' \
    && printf '%s' "$out" | grep -q 'pass source          : unavailable'; then
    ok "--check failing privilege test returns rc 1 with structured lines"
else
    bad "F10 fail rc=$rc out=$out"
fi

# 11. regressions: argument pass-through, --, exit codes, no source, no temp files
new_home regargs
out=$(env -u SUDO_PASS -u SUDO_ASKPASS HOME="$H" PATH="$STUB:$ORIG_PATH" SUDO_LOG="$LOG" \
    SUDO_PASS="$SECRET" "$TARGET" echo 'a b' '' '--' '-n' '*.txt' 2>&1)
if grep -q 'ARGC=6 ARG0=<echo> ARG1=<a b> ARG2=<> ARG3=<--> ARG4=<-n> ARG5=<\*.txt>' "$LOG"; then
    ok "argument pass-through exact (including empty/--/-n/glob)"
else
    bad "args log=$(cat "$LOG")"
fi
: > "$LOG"
env -u SUDO_PASS -u SUDO_ASKPASS HOME="$H" PATH="$STUB:$ORIG_PATH" SUDO_LOG="$LOG" \
    SUDO_PASS="$SECRET" "$TARGET" -- echo -n '' >/dev/null 2>&1
if grep -q 'ARGC=3 ARG0=<echo> ARG1=<-n> ARG2=<>' "$LOG"; then
    ok "wrapper -- not forwarded twice"
else
    bad "wrapper -- log=$(cat "$LOG")"
fi

for want in 3 100; do
    : > "$LOG"
    env -u SUDO_PASS -u SUDO_ASKPASS HOME="$H" PATH="$STUB:$ORIG_PATH" SUDO_LOG="$LOG" \
        SUDO_PASS="$SECRET" STUB_RC=$want "$TARGET" true >/dev/null 2>&1
    rc=$?
    lines=$(wc -l < "$LOG")
    [ "$rc" -eq "$want" ] && [ "$lines" -eq 1 ] \
        && ok "rc $want passed through, single attempt" \
        || bad "rc $want -> rc=$rc attempts=$lines"
done

new_home regtmp
mkdir -p "$ROOT/tmpwatch"
out=$(env -u SUDO_PASS -u SUDO_ASKPASS HOME="$H" PATH="$STUB:$ORIG_PATH" SUDO_LOG="$LOG" \
    TMPDIR="$ROOT/tmpwatch" SUDO_PASS="$SECRET" "$TARGET" true 2>&1); rc=$?
left=$(ls -A "$ROOT/tmpwatch" 2>/dev/null | wc -l)
[ "$rc" -eq 0 ] && [ "$left" -eq 0 ] \
    && ok "no temp files created under TMPDIR" \
    || bad "temp files left=$left rc=$rc"

exit "$fail"