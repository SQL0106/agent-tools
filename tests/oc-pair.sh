#!/usr/bin/env bash
# oc-pair regression tests using PATH stubs only.
# No real opencode invocations, no network, no service changes.
set -u

SRC=$(cd "$(dirname "$0")/.." && pwd)
TARGET=${OC_PAIR_BIN:-$SRC/bin/oc-pair}
WORK=$(mktemp -d "${TMPDIR:-/tmp}/oc-pair-test.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

ORIG_PATH=$PATH
STUB_ALL="$WORK/bin-all"
mkdir -p "$STUB_ALL"

fail=0
ok()  { printf 'ok   %s\n' "$*"; }
bad() { printf 'FAIL %s\n' "$*"; fail=1; }

# Symlink the shell utilities oc-pair relies on from the real PATH.
for tool in bash env timeout grep head sed awk sort date sleep tr cat hostname; do
  path=$(PATH="$ORIG_PATH" command -v "$tool" 2>/dev/null) || {
    printf 'FAIL test setup: required host command not found: %s\n' "$tool" >&2
    exit 1
  }
  ln -s "$path" "$STUB_ALL/$tool"
done

cat > "$STUB_ALL/opencode" <<'STUB'
#!/usr/bin/env bash
if [ -n "${STUB_OC_LOG:-}" ]; then
  printf '%s\n' "$*" >> "$STUB_OC_LOG"
fi
if [ "${STUB_OC_REQUIRE_NOPROXY:-0}" = 1 ]; then
  for v in http_proxy https_proxy all_proxy ftp_proxy \
           HTTP_PROXY HTTPS_PROXY ALL_PROXY FTP_PROXY NO_PROXY no_proxy; do
    if [ -n "${!v:-}" ]; then
      printf 'stopped\n'
      exit 0
    fi
  done
fi
if [ "${STUB_OC_STATUS_SLEEP:-0}" != 0 ] && [ "$1 $2" = "service status" ]; then
  sleep "$STUB_OC_STATUS_SLEEP"
fi
if [ "${STUB_OC_PAIR_SLEEP:-0}" != 0 ] && [ "$1" = "pair" ]; then
  sleep "$STUB_OC_PAIR_SLEEP"
fi
case "$1 $2" in
  "service status")
    if [ "${STUB_OC_STATUS_MODE:-up}" = "down" ]; then
      printf 'stopped\n'
      exit 0
    fi
    printf '%s\n' "${STUB_OC_STATUS_URL:-http://[::]:49374}"
    exit 0
    ;;
  "service set") exit "${STUB_OC_SET_RC:-0}" ;;
  "service start"|"service restart") exit "${STUB_OC_START_RC:-0}" ;;
esac
if [ "$1" = "pair" ]; then
  printf '%s\n' "${STUB_OC_PAIR_OUT:-http://127.0.0.1:49374/auth/connect/testtoken}"
  exit "${STUB_OC_PAIR_RC:-0}"
fi
exit 1
STUB

cat > "$STUB_ALL/curl" <<'STUB'
#!/usr/bin/env bash
if [ -n "${STUB_CURL_LOG:-}" ]; then
  printf '%s\n' "$*" >> "$STUB_CURL_LOG"
fi
if [ "${STUB_CURL_FAIL:-0}" = 1 ]; then
  printf '000'
  exit 7
fi
printf '%s' "${STUB_CURL_CODE:-200}"
exit 0
STUB

cat > "$STUB_ALL/ss" <<'STUB'
#!/usr/bin/env bash
printf 'LISTEN 0 512 %s *:*\n' "${STUB_SS_ADDR:-*:49374}"
STUB

cat > "$STUB_ALL/ip" <<'STUB'
#!/usr/bin/env bash
if [ -n "${STUB_IP_OUT:-}" ]; then
  printf '%s\n' "$STUB_IP_OUT"
  exit 0
fi
printf '%s\n' \
  "2: wlan0    inet 192.168.1.100/24 scope global wlan0" \
  "3: wlan0    inet6 2001:db8::5/64 scope global"
STUB

chmod 755 "$STUB_ALL/opencode" "$STUB_ALL/curl" "$STUB_ALL/ss" "$STUB_ALL/ip"

# Directory with one stub removed, to test dependency preflight.
make_omit() {   # $1=destination $2=omitted command
  local dir="$1" omit="$2" f
  mkdir -p "$dir"
  for f in "$STUB_ALL"/*; do
    [ "${f##*/}" = "$omit" ] && continue
    ln -s "$f" "$dir/${f##*/}"
  done
}

# --- --help: complete usage, no leaked code ---
out=$("$TARGET" --help 2>&1); rc=$?
if [ "$rc" -eq 0 ] && printf '%s\n' "$out" | grep -q '^Usage: oc-pair' \
  && printf '%s\n' "$out" | grep -q -- '--local' \
  && printf '%s\n' "$out" | grep -q -- '--lock' \
  && printf '%s\n' "$out" | grep -q -- '--v4' \
  && printf '%s\n' "$out" | grep -q -- '--mask' \
  && printf '%s\n' "$out" | grep -q -- '-h, --help' \
  && printf '%s\n' "$out" | grep -q 'never touch' \
  && ! printf '%s\n' "$out" | grep -qE 'set -uo pipefail|^EXPOSE=|^LOOP=|OC_PAIR_TIMEOUT='; then
  ok "--help prints usage without leaking code"
else
  bad "--help output invalid (rc=$rc)"
fi

# --- unknown option ---
out=$("$TARGET" --no-such-option 2>&1); rc=$?
[ "$rc" -eq 2 ] && printf '%s' "$out" | grep -q 'unknown option' \
  && ok "unknown option rejects with rc=2" || bad "unknown option (rc=$rc)"

# --- conflicting modes: rejected before any opencode call ---
for combo in "local v4" "lock v4" "local lock"; do
  set -- $combo
  LOG="$WORK/conflict-$1-$2.log"; : > "$LOG"
  out=$(env PATH="$STUB_ALL" STUB_OC_LOG="$LOG" "$TARGET" "--$1" "--$2" 2>&1); rc=$?
  if [ "$rc" -eq 2 ] && printf '%s' "$out" | grep -q 'conflicting options' && [ ! -s "$LOG" ]; then
    ok "--$1 --$2 rejected before opencode runs"
  else
    bad "--$1 --$2 (rc=$rc, log=$(wc -c < "$LOG") bytes)"
  fi
done

# --- dependency preflight ---
for dep in curl ss ip; do
  dir="$WORK/bin-no-$dep"
  make_omit "$dir" "$dep"
  out=$(env PATH="$dir" "$TARGET" --local 2>&1); rc=$?
  if [ "$rc" -eq 1 ] && printf '%s' "$out" | grep -q "required command not found: $dep"; then
    ok "missing $dep reports clear error"
  else
    bad "missing $dep (rc=$rc)"
  fi
done

# --- --local happy path under hostile proxy env ---
LOG_OC="$WORK/local-oc.log"; LOG_CURL="$WORK/local-curl.log"; ERR="$WORK/local.err"
: > "$LOG_OC"; : > "$LOG_CURL"; : > "$ERR"
out=$(env PATH="$STUB_ALL" STUB_OC_LOG="$LOG_OC" STUB_CURL_LOG="$LOG_CURL" \
  STUB_OC_REQUIRE_NOPROXY=1 \
  http_proxy=http://127.0.0.1:1 https_proxy=http://127.0.0.1:1 all_proxy=socks5://127.0.0.1:1 \
  ftp_proxy=http://127.0.0.1:1 HTTP_PROXY=http://127.0.0.1:1 HTTPS_PROXY=http://127.0.0.1:1 \
  ALL_PROXY=socks5://127.0.0.1:1 FTP_PROXY=http://127.0.0.1:1 \
  NO_PROXY='localhost,127.0.0.1,::1' no_proxy='localhost,127.0.0.1,::1' \
  "$TARGET" --local 2>"$ERR"); rc=$?
if [ "$rc" -eq 0 ] \
  && printf '%s' "$out" | grep -q 'auth/connect/testtoken' \
  && printf '%s' "$out" | grep -q '^opencode serve (' \
  && printf '%s' "$out" | grep -q '^listening: \*:49374 (hostname=::)$' \
  && printf '%s' "$out" | grep -q '^💻 localhost  ' \
  && printf '%s' "$out" | grep -q '^🏠 LAN IPv4 (wlan0)  ' \
  && printf '%s' "$out" | grep -q '^🌍 Public IPv6 (wlan0)  ' \
  && printf '%s' "$out" | grep -q 'http://localhost:49374/auth/connect/testtoken' \
  && printf '%s' "$out" | grep -q '^One-time links generated at ' \
  && printf '%s' "$out" | grep -q 'all rows share one token and expire in 5 minutes\.' \
  && ! printf '%s' "$out" | grep -q 'Local' \
  && ! printf '%s' "$out" | grep -q '^  ' \
  && [ "$(printf '%s\n' "$out" | grep -c 'http://localhost:49374/auth/connect/testtoken')" -eq 1 ] \
  && ! printf '%s' "$out" | grep -q 'http://127\.0\.0\.1:49374/auth/connect/testtoken' \
  && ! grep -qE 'service (set|start|restart)' "$LOG_OC" \
  && grep -q '^service status$' "$LOG_OC" \
  && grep -q '^pair$' "$LOG_OC" \
  && [ -s "$LOG_CURL" ] \
  && ! grep -vq -- '--noproxy' "$LOG_CURL"; then
  ok "--local ignores ambient proxies and stays read-only"
else
  bad "--local proxy/read-only regression (rc=$rc, stderr=$(cat "$ERR"))"
fi

# --- one-time token is not consumed by oc-pair's own probes ---
LOG_OC="$WORK/noconsume-oc.log"; LOG_CURL="$WORK/noconsume-curl.log"; ERR="$WORK/noconsume.err"
: > "$LOG_OC"; : > "$LOG_CURL"; : > "$ERR"
out=$(env PATH="$STUB_ALL" STUB_OC_LOG="$LOG_OC" STUB_CURL_LOG="$LOG_CURL" \
  "$TARGET" --local 2>"$ERR"); rc=$?
if [ "$rc" -eq 0 ] \
  && [ "$(grep -c '^pair$' "$LOG_OC")" -eq 1 ] \
  && [ -s "$LOG_CURL" ] \
  && ! grep -q '/auth/connect' "$LOG_CURL" \
  && ! grep -q 'testtoken' "$LOG_CURL" \
  && printf '%s' "$out" | grep -q 'http://localhost:49374/auth/connect/testtoken'; then
  ok "pairing token issued once and never touched by reachability probes"
else
  bad "token consumption regression (rc=$rc, pair_calls=$(grep -c '^pair$' "$LOG_OC"), stderr=$(cat "$ERR"))"
fi

# --- expiry minutes are parsed from opencode pair output ---
PAIR_TTL_10=$(printf 'Open a link to connect. Links work once and expire in 10 minutes.\nhttp://127.0.0.1:49374/auth/connect/testtoken')
out=$(env PATH="$STUB_ALL" STUB_OC_PAIR_OUT="$PAIR_TTL_10" \
  "$TARGET" --local --mask 2>"$WORK/ttl10.err"); rc=$?
if [ "$rc" -eq 0 ] \
  && printf '%s' "$out" | grep -q '^One-time links generated at ' \
  && printf '%s' "$out" | grep -q 'all rows share one token and expire in 10 minutes\.'; then
  ok "closing note reports the parsed token lifetime"
else
  bad "token lifetime parse (rc=$rc, stderr=$(cat "$WORK/ttl10.err"))"
fi

# --- --mask redacts the token in printed links ---
out=$(env PATH="$STUB_ALL" "$TARGET" --local --mask 2>"$WORK/mask.err"); rc=$?
if [ "$rc" -eq 0 ] \
  && printf '%s' "$out" | grep -q 'auth/connect/test…oken' \
  && ! printf '%s' "$out" | grep -q 'auth/connect/testtoken' \
  && printf '%s' "$out" | grep -q 'localhost'; then
  ok "--mask prints redacted links only"
else
  bad "--mask regression (rc=$rc, stderr=$(cat "$WORK/mask.err"))"
fi

# --- --local never restarts even when hostname/listeners differ ---
LOG_OC="$WORK/local-mismatch-oc.log"; : > "$LOG_OC"
out=$(env PATH="$STUB_ALL" STUB_OC_LOG="$LOG_OC" \
  STUB_OC_STATUS_URL='http://127.0.0.1:49374' STUB_SS_ADDR='127.0.0.1:49374' \
  "$TARGET" --local 2>"$WORK/local-mismatch.err"); rc=$?
if [ "$rc" -eq 0 ] && ! grep -qE 'service (set|start|restart)' "$LOG_OC"; then
  ok "--local does not touch a loopback-only service"
else
  bad "--local mutated a loopback-only service (rc=$rc)"
fi

# --- stopped service: --local fails without starting it ---
LOG_OC="$WORK/stopped-oc.log"; : > "$LOG_OC"
out=$(env PATH="$STUB_ALL" STUB_OC_LOG="$LOG_OC" STUB_OC_STATUS_MODE=down \
  "$TARGET" --local 2>&1); rc=$?
if [ "$rc" -eq 1 ] && printf '%s' "$out" | grep -q 'service not running' \
  && ! grep -qE 'service (set|start|restart)' "$LOG_OC"; then
  ok "stopped service: --local reports error without starting"
else
  bad "stopped service --local (rc=$rc)"
fi

# --- zero verified links must fail ---
ERR="$WORK/zero.err"
out=$(env PATH="$STUB_ALL" STUB_CURL_FAIL=1 "$TARGET" --local 2>"$ERR"); rc=$?
if [ "$rc" -eq 1 ] && grep -q 'no reachable link passed verification' "$ERR"; then
  ok "zero reachable links exits 1"
else
  bad "zero reachable links (rc=$rc)"
fi

# --- token parse failure must fail ---
ERR="$WORK/notoken.err"
out=$(env PATH="$STUB_ALL" STUB_OC_PAIR_OUT='pairing output format changed' \
  "$TARGET" --local 2>"$ERR"); rc=$?
if [ "$rc" -eq 1 ] && grep -q 'could not parse a pairing token' "$ERR"; then
  ok "missing pairing token exits 1 with diagnostic"
else
  bad "missing pairing token (rc=$rc)"
fi

# --- opencode service status timeout ---
ERR="$WORK/status-timeout.err"; LOG_OC="$WORK/status-timeout.log"; : > "$LOG_OC"
start=$(date +%s)
out=$(env PATH="$STUB_ALL" STUB_OC_LOG="$LOG_OC" STUB_OC_STATUS_SLEEP=5 \
  OC_PAIR_TIMEOUT=1 "$TARGET" --local 2>"$ERR"); rc=$?
elapsed=$(( $(date +%s) - start ))
if [ "$rc" -eq 1 ] && grep -q 'opencode service status timed out after 1s' "$ERR" \
  && [ "$elapsed" -lt 4 ] && ! grep -qE 'service (set|start|restart)' "$LOG_OC"; then
  ok "status timeout is bounded, reported, and does not mutate service"
else
  bad "status timeout (rc=$rc elapsed=${elapsed}s)"
fi

# --- opencode pair timeout ---
ERR="$WORK/pair-timeout.err"
start=$(date +%s)
out=$(env PATH="$STUB_ALL" STUB_OC_PAIR_SLEEP=5 OC_PAIR_TIMEOUT=1 \
  "$TARGET" --local 2>"$ERR"); rc=$?
elapsed=$(( $(date +%s) - start ))
if [ "$rc" -eq 1 ] && grep -q 'opencode pair timed out after 1s' "$ERR" \
  && [ "$elapsed" -lt 4 ]; then
  ok "pair timeout is bounded and exits non-zero"
else
  bad "pair timeout (rc=$rc elapsed=${elapsed}s)"
fi

# --- service set failure stops before restart ---
ERR="$WORK/setfail.err"; LOG_OC="$WORK/setfail.log"; : > "$LOG_OC"
out=$(env PATH="$STUB_ALL" STUB_OC_LOG="$LOG_OC" \
  STUB_OC_STATUS_URL='http://127.0.0.1:49374' STUB_SS_ADDR='127.0.0.1:49374' \
  STUB_OC_SET_RC=1 "$TARGET" -y 2>"$ERR"); rc=$?
if [ "$rc" -eq 1 ] && grep -q 'service set hostname :: failed' "$ERR" \
  && grep -q '^service set hostname ::$' "$LOG_OC" \
  && ! grep -qE '^service (start|restart)$' "$LOG_OC"; then
  ok "service set failure aborts before restart"
else
  bad "service set failure (rc=$rc)"
fi

# --- wait_up verifies hostname/listeners after restart ---
ERR="$WORK/waitup.err"; LOG_OC="$WORK/waitup.log"; : > "$LOG_OC"
out=$(env PATH="$STUB_ALL" STUB_OC_LOG="$LOG_OC" \
  STUB_OC_STATUS_URL='http://[::]:49374' STUB_SS_ADDR='127.0.0.1:49374' \
  OC_PAIR_WAIT=1 "$TARGET" -y 2>"$ERR"); rc=$?
if [ "$rc" -eq 1 ] && grep -q 'did not settle on hostname=::' "$ERR"; then
  ok "wait_up rejects incomplete listeners"
else
  bad "wait_up listener check (rc=$rc, stderr=$(cat "$ERR"))"
fi

exit "$fail"