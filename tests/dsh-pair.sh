#!/usr/bin/env bash
# dsh-pair regression tests using PATH stubs only.
# No real systemctl/journalctl/curl invocations, no network, no service changes.
set -u

SRC=$(cd "$(dirname "$0")/.." && pwd)
TARGET=${DSH_PAIR_BIN:-$SRC/bin/dsh-pair}
WORK=$(mktemp -d "${TMPDIR:-/tmp}/dsh-pair-test.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

ORIG_PATH=$PATH
STUB_ALL="$WORK/bin-all"
mkdir -p "$STUB_ALL"

fail=0
ok()  { printf 'ok   %s\n' "$*"; }
bad() { printf 'FAIL %s\n' "$*"; fail=1; }

# Symlink the shell utilities dsh-pair relies on from the real PATH.
for tool in bash env timeout grep head sed awk sort date sleep tr cat tail mktemp rm id; do
  path=$(PATH="$ORIG_PATH" command -v "$tool" 2>/dev/null) || {
    printf 'FAIL test setup: required host command not found: %s\n' "$tool" >&2
    exit 1
  }
  ln -s "$path" "$STUB_ALL/$tool"
done

cat > "$STUB_ALL/hostname" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "${STUB_HOSTNAME:-test-host}"
STUB

cat > "$STUB_ALL/systemctl" <<'STUB'
#!/usr/bin/env bash
if [ -n "${STUB_SYSTEMCTL_LOG:-}" ]; then
  printf '%s\n' "$*" >> "$STUB_SYSTEMCTL_LOG"
fi
if [ "${STUB_SYSTEMCTL_REQUIRE_NOPROXY:-0}" = 1 ]; then
  for v in http_proxy https_proxy all_proxy ftp_proxy \
           HTTP_PROXY HTTPS_PROXY ALL_PROXY FTP_PROXY NO_PROXY no_proxy; do
    if [ -n "${!v:-}" ]; then
      printf 'proxy env leaked: %s\n' "$v" >&2
      exit 1
    fi
  done
fi
case "$*" in
  *"is-active"*)
    [ "${STUB_SYSTEMCTL_ACTIVE_SLEEP:-0}" != 0 ] && exec sleep "$STUB_SYSTEMCTL_ACTIVE_SLEEP"
    case "${STUB_SYSTEMCTL_STATE:-active}" in
      active)   exit 0 ;;
      inactive) exit 3 ;;
      error)    exit 1 ;;
    esac
    exit 0
    ;;
  *"show -p InvocationID"*)
    printf '%s\n' "${STUB_INVOCATION:-inv-test}"
    exit 0
    ;;
  *" start "*|*"restart"*)
    exit "${STUB_SYSTEMCTL_RC:-0}"
    ;;
esac
exit 0
STUB

cat > "$STUB_ALL/journalctl" <<'STUB'
#!/usr/bin/env bash
if [ -n "${STUB_JOURNAL_LOG:-}" ]; then
  printf '%s\n' "$*" >> "$STUB_JOURNAL_LOG"
fi
if [ "${STUB_JOURNAL_REQUIRE_NOPROXY:-0}" = 1 ]; then
  for v in http_proxy https_proxy all_proxy ftp_proxy \
           HTTP_PROXY HTTPS_PROXY ALL_PROXY FTP_PROXY NO_PROXY no_proxy; do
    if [ -n "${!v:-}" ]; then
      printf 'proxy env leaked: %s\n' "$v" >&2
      exit 1
    fi
  done
fi
case "$*" in
  *"-n 0"*)
    if [ "${STUB_JOURNAL_USER_OK:-1}" = 1 ]; then
      exit 0
    fi
    exit 1
    ;;
esac
if [ -n "${STUB_JOURNAL_TOKEN:-}" ]; then
  if [ -n "${STUB_EXPECT_INVOCATION:-}" ]; then
    case "$*" in
      *"_SYSTEMD_INVOCATION_ID=${STUB_EXPECT_INVOCATION}"*) ;;
      *) exit 0 ;;
    esac
  fi
  [ "${STUB_JOURNAL_SLEEP:-0}" != 0 ] && exec sleep "$STUB_JOURNAL_SLEEP"
  printf 'dsh web: http://127.0.0.1:3080/?token=%s\n' "$STUB_JOURNAL_TOKEN"
fi
exit 0
STUB

cat > "$STUB_ALL/curl" <<'STUB'
#!/usr/bin/env bash
if [ -n "${STUB_CURL_LOG:-}" ]; then
  printf '%s\n' "$*" >> "$STUB_CURL_LOG"
fi
if [ "${STUB_CURL_REQUIRE_NOPROXY:-0}" = 1 ]; then
  for v in http_proxy https_proxy all_proxy ftp_proxy \
           HTTP_PROXY HTTPS_PROXY ALL_PROXY FTP_PROXY NO_PROXY no_proxy; do
    if [ -n "${!v:-}" ]; then
      printf '000'
      exit 9
    fi
  done
  case "$*" in
    *"--noproxy"*) ;;
    *) printf '000'; exit 9 ;;
  esac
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
if [ "${STUB_SS_ONLY_LOCAL:-0}" = 1 ]; then
  printf 'LISTEN 0 512 127.0.0.1:3080 0.0.0.0:*\n'
else
  printf 'LISTEN 0 512 127.0.0.1:3080 0.0.0.0:*\n'
  printf 'LISTEN 0 512 192.168.1.100:3080 0.0.0.0:*\n'
  printf 'LISTEN 0 512 [::]:3080 [::]:*\n'
fi
STUB

cat > "$STUB_ALL/ip" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' \
  "2: wlan0    inet 192.168.1.100/24 scope global wlan0" \
  "3: wlan0    inet6 2001:db8::5/64 scope global" \
  "4: Meta     inet 198.18.0.1/30 scope global" \
  "5: docker0  inet 172.17.0.1/16 scope global"
STUB

chmod 755 "$STUB_ALL/hostname" "$STUB_ALL/systemctl" "$STUB_ALL/journalctl" \
  "$STUB_ALL/curl" "$STUB_ALL/ss" "$STUB_ALL/ip"

# Directory with one stub removed, to test dependency preflight.
make_omit() {   # $1=destination $2=omitted command
  local dir="$1" omit="$2" f
  mkdir -p "$dir"
  for f in "$STUB_ALL"/*; do
    [ "${f##*/}" = "$omit" ] && continue
    ln -s "$f" "$dir/${f##*/}"
  done
}

FAKE_TOKEN=testtoken0123456789

# --- --help: complete usage, no leaked code ---
out=$("$TARGET" --help 2>&1); rc=$?
if [ "$rc" -eq 0 ] && printf '%s\n' "$out" | grep -q '^Usage: dsh-pair' \
  && printf '%s\n' "$out" | grep -q -- '--local' \
  && printf '%s\n' "$out" | grep -q -- '--restart' \
  && printf '%s\n' "$out" | grep -q -- '--mask' \
  && printf '%s\n' "$out" | grep -q -- '-h, --help' \
  && printf '%s\n' "$out" | grep -q 'DSH_PAIR_TIMEOUT' \
  && ! printf '%s\n' "$out" | grep -qE 'set -uo pipefail|^PORT=|^UNIT=|^CMD_TIMEOUT='; then
  ok "--help prints usage without leaking code"
else
  bad "--help output invalid (rc=$rc)"
fi

# --- unknown option ---
out=$("$TARGET" --no-such-option 2>&1); rc=$?
[ "$rc" -eq 2 ] && printf '%s' "$out" | grep -q 'unknown option' \
  && ok "unknown option rejects with rc=2" || bad "unknown option (rc=$rc)"

# --- conflicting modes: rejected before any service or journal call ---
LOG_SC="$WORK/conflict-sc.log"; LOG_J="$WORK/conflict-j.log"; : > "$LOG_SC"; : > "$LOG_J"
out=$(env PATH="$STUB_ALL" XDG_RUNTIME_DIR="$WORK" \
  STUB_SYSTEMCTL_LOG="$LOG_SC" STUB_JOURNAL_LOG="$LOG_J" \
  "$TARGET" --local --restart 2>&1); rc=$?
if [ "$rc" -eq 2 ] && printf '%s' "$out" | grep -q 'conflicting options' \
  && [ ! -s "$LOG_SC" ] && [ ! -s "$LOG_J" ]; then
  ok "--local --restart rejected before commands run"
else
  bad "--local --restart (rc=$rc)"
fi

# --- invalid environment values ---
for kv in "DSH_PAIR_WAIT=0" "DSH_PAIR_WAIT=abc" "DSH_PAIR_TIMEOUT=0" "DSH_PAIR_TIMEOUT=x"; do
  out=$(env PATH="$STUB_ALL" XDG_RUNTIME_DIR="$WORK" "$kv" "$TARGET" --local 2>&1); rc=$?
  if [ "$rc" -eq 2 ] && printf '%s' "$out" | grep -q 'must be a positive integer'; then
    ok "$kv rejected with rc=2"
  else
    bad "$kv (rc=$rc)"
  fi
done

# --- dependency preflight ---
for dep in curl ss ip systemctl journalctl hostname; do
  dir="$WORK/bin-no-$dep"
  make_omit "$dir" "$dep"
  out=$(env PATH="$dir" XDG_RUNTIME_DIR="$WORK" "$TARGET" --local 2>&1); rc=$?
  if [ "$rc" -eq 1 ] && printf '%s' "$out" | grep -q "required command not found: $dep"; then
    ok "missing $dep reports clear error"
  else
    bad "missing $dep (rc=$rc)"
  fi
done

# --- --local happy path under hostile proxy env --mask ---
LOG_SC="$WORK/local-sc.log"; LOG_J="$WORK/local-j.log"; LOG_C="$WORK/local-curl.log"; ERR="$WORK/local.err"
: > "$LOG_SC"; : > "$LOG_J"; : > "$LOG_C"; : > "$ERR"
out=$(env PATH="$STUB_ALL" XDG_RUNTIME_DIR="$WORK" \
  STUB_SYSTEMCTL_LOG="$LOG_SC" STUB_JOURNAL_LOG="$LOG_J" STUB_CURL_LOG="$LOG_C" \
  STUB_SYSTEMCTL_REQUIRE_NOPROXY=1 STUB_JOURNAL_REQUIRE_NOPROXY=1 STUB_CURL_REQUIRE_NOPROXY=1 \
  STUB_JOURNAL_TOKEN="$FAKE_TOKEN" STUB_EXPECT_INVOCATION=inv-test \
  http_proxy=http://127.0.0.1:1 https_proxy=http://127.0.0.1:1 all_proxy=socks5://127.0.0.1:1 \
  ftp_proxy=http://127.0.0.1:1 HTTP_PROXY=http://127.0.0.1:1 HTTPS_PROXY=http://127.0.0.1:1 \
  ALL_PROXY=socks5://127.0.0.1:1 FTP_PROXY=http://127.0.0.1:1 \
  NO_PROXY='localhost,127.0.0.1,::1' no_proxy='localhost,127.0.0.1,::1' \
  "$TARGET" --local --mask 2>"$ERR"); rc=$?
if [ "$rc" -eq 0 ] \
  && printf '%s' "$out" | grep -q 'DeepSeek Harness WebUI (test-host:3080)' \
  && printf '%s' "$out" | grep -q '^listening: 127.0.0.1:3080 192.168.1.100:3080 \[::\]:3080$' \
  && printf '%s' "$out" | grep -qF "http://localhost:3080/?token=${FAKE_TOKEN:0:4}…${FAKE_TOKEN: -4}" \
  && ! printf '%s' "$out" | grep -q "$FAKE_TOKEN" \
  && [ "$(printf '%s\n' "$out" | grep -c 'http://')" -eq 1 ] \
  && printf '%s' "$out" | grep -q '💻 localhost' \
  && ! printf '%s' "$out" | grep -q '^  ' \
  && grep -q '^--user is-active --quiet dsh-web$' "$LOG_SC" \
  && grep -q '^--user show -p InvocationID --value dsh-web$' "$LOG_SC" \
  && grep -q '_SYSTEMD_INVOCATION_ID=inv-test' "$LOG_J" \
  && ! grep -qE ' (start|restart) ' "$LOG_SC" \
  && [ -s "$LOG_C" ] \
  && ! grep -vq -- '--noproxy' "$LOG_C"; then
  ok "--local ignores ambient proxies, stays read-only, and masks token"
else
  bad "--local proxy/read-only/mask regression (rc=$rc, stderr=$(cat "$ERR"))"
fi

# --- --local refuses to start an inactive service ---
LOG_SC="$WORK/local-inactive-sc.log"; : > "$LOG_SC"
out=$(env PATH="$STUB_ALL" XDG_RUNTIME_DIR="$WORK" \
  STUB_SYSTEMCTL_LOG="$LOG_SC" STUB_SYSTEMCTL_STATE=inactive \
  "$TARGET" --local 2>&1); rc=$?
if [ "$rc" -eq 1 ] && printf '%s' "$out" | grep -q 'service dsh-web is not running' \
  && ! grep -qE ' (start|restart) ' "$LOG_SC"; then
  ok "--local reports stopped service without starting it"
else
  bad "--local inactive service (rc=$rc)"
fi

# --- default mode active: localhost + interface links, fake-ip filtered ---
out=$(env PATH="$STUB_ALL" XDG_RUNTIME_DIR="$WORK" \
  STUB_JOURNAL_TOKEN="$FAKE_TOKEN" "$TARGET" 2>"$WORK/default.err"); rc=$?
if [ "$rc" -eq 0 ] \
  && printf '%s' "$out" | grep -q '^DeepSeek Harness WebUI (test-host:3080)$' \
  && printf '%s' "$out" | grep -q 'http://localhost:3080/?token='"$FAKE_TOKEN" \
  && printf '%s' "$out" | grep -q '^💻 localhost  ' \
  && printf '%s' "$out" | grep -q '^🏠 LAN IPv4 (wlan0)  ' \
  && printf '%s' "$out" | grep -q '^🌍 Public IPv6 (wlan0)  ' \
  && printf '%s' "$out" | grep -q 'http://192.168.1.100:3080/?token='"$FAKE_TOKEN" \
  && printf '%s' "$out" | grep -q 'http://\[2001:db8::5\]:3080/?token='"$FAKE_TOKEN" \
  && ! printf '%s' "$out" | grep -qE 'Meta|docker0|198\.18\.' \
  && ! printf '%s' "$out" | grep -q '^  ' \
  && printf '%s' "$out" | grep -q 'The token changes on every dsh-web restart'; then
  ok "default mode prints verified localhost + interface links"
else
  bad "default mode links (rc=$rc, stderr=$(cat "$WORK/default.err"))"
fi

# --- relay warnings only outside --local ---
ERR="$WORK/relay.err"
out=$(env PATH="$STUB_ALL" XDG_RUNTIME_DIR="$WORK" STUB_SS_ONLY_LOCAL=1 \
  STUB_JOURNAL_TOKEN="$FAKE_TOKEN" "$TARGET" 2>"$ERR"); rc=$?
if [ "$rc" -eq 0 ] \
  && grep -q 'relay has no LAN IPv4 listener on port 3080' "$ERR" \
  && grep -q 'relay has no \[::\] listener' "$ERR"; then
  ok "default mode warns on missing relay listeners"
else
  bad "relay warnings (rc=$rc, stderr=$(cat "$ERR"))"
fi
ERR="$WORK/relay-local.err"
out=$(env PATH="$STUB_ALL" XDG_RUNTIME_DIR="$WORK" STUB_SS_ONLY_LOCAL=1 \
  STUB_JOURNAL_TOKEN="$FAKE_TOKEN" "$TARGET" --local --mask 2>"$ERR"); rc=$?
if [ "$rc" -eq 0 ] && [ ! -s "$ERR" ]; then
  ok "--local suppresses relay listener warnings"
else
  bad "--local relay warnings (rc=$rc, stderr=$(cat "$ERR"))"
fi

# --- zero verified links must fail ---
ERR="$WORK/zero.err"
out=$(env PATH="$STUB_ALL" XDG_RUNTIME_DIR="$WORK" STUB_CURL_FAIL=1 \
  STUB_JOURNAL_TOKEN="$FAKE_TOKEN" "$TARGET" --local --mask 2>"$ERR"); rc=$?
if [ "$rc" -eq 1 ] && grep -q 'no reachable link passed verification' "$ERR"; then
  ok "zero reachable links exits 1"
else
  bad "zero reachable links (rc=$rc)"
fi

# --- missing launch URL times out bounded ---
ERR="$WORK/notoken.err"
start=$(date +%s)
out=$(env PATH="$STUB_ALL" XDG_RUNTIME_DIR="$WORK" DSH_PAIR_WAIT=1 \
  "$TARGET" --local --mask 2>"$ERR"); rc=$?
elapsed=$(( $(date +%s) - start ))
if [ "$rc" -eq 1 ] && grep -q 'no launch URL in journal for dsh-web within 1s' "$ERR" \
  && [ "$elapsed" -lt 4 ]; then
  ok "missing launch URL times out and exits 1"
else
  bad "missing launch URL (rc=$rc elapsed=${elapsed}s stderr=$(cat "$ERR"))"
fi

# --- external call timeout is bounded ---
ERR="$WORK/jtimeout.err"
start=$(date +%s)
out=$(env PATH="$STUB_ALL" XDG_RUNTIME_DIR="$WORK" STUB_JOURNAL_SLEEP=5 \
  STUB_JOURNAL_TOKEN="$FAKE_TOKEN" DSH_PAIR_TIMEOUT=1 DSH_PAIR_WAIT=1 \
  "$TARGET" --local --mask 2>"$ERR"); rc=$?
elapsed=$(( $(date +%s) - start ))
if [ "$rc" -eq 1 ] && [ "$elapsed" -lt 4 ]; then
  ok "journal read timeout is bounded"
else
  bad "journal timeout (rc=$rc elapsed=${elapsed}s)"
fi

ERR="$WORK/sctimeout.err"; LOG_SC="$WORK/sctimeout.log"; : > "$LOG_SC"
start=$(date +%s)
out=$(env PATH="$STUB_ALL" XDG_RUNTIME_DIR="$WORK" STUB_SYSTEMCTL_LOG="$LOG_SC" \
  STUB_SYSTEMCTL_ACTIVE_SLEEP=5 DSH_PAIR_TIMEOUT=1 "$TARGET" --local 2>"$ERR"); rc=$?
elapsed=$(( $(date +%s) - start ))
if [ "$rc" -eq 1 ] && grep -q 'systemctl is-active timed out after 1s' "$ERR" \
  && [ "$elapsed" -lt 4 ] && ! grep -qE ' (start|restart) ' "$LOG_SC"; then
  ok "systemctl timeout is bounded and does not mutate service"
else
  bad "systemctl timeout (rc=$rc elapsed=${elapsed}s stderr=$(cat "$ERR"))"
fi

# --- journal unreadable ---
out=$(env PATH="$STUB_ALL" XDG_RUNTIME_DIR="$WORK" STUB_JOURNAL_USER_OK=0 \
  "$TARGET" --local 2>&1); rc=$?
if [ "$rc" -eq 1 ] && printf '%s' "$out" | grep -q 'cannot read the journal'; then
  ok "unreadable journal reports clear error"
else
  bad "unreadable journal (rc=$rc)"
fi

# --- restart without -y refuses in non-interactive stdin ---
LOG_SC="$WORK/restart-refuse.log"; : > "$LOG_SC"
out=$(env PATH="$STUB_ALL" XDG_RUNTIME_DIR="$WORK" STUB_SYSTEMCTL_LOG="$LOG_SC" \
  "$TARGET" --restart < /dev/null 2>&1); rc=$?
if [ "$rc" -eq 1 ] && printf '%s' "$out" | grep -q 'non-interactive stdin; pass -y' \
  && ! grep -qE ' (start|restart) ' "$LOG_SC"; then
  ok "--restart without -y cancels in non-interactive mode"
else
  bad "--restart refusal (rc=$rc)"
fi

# --- restart with -y calls systemctl restart ---
LOG_SC="$WORK/restart-yes.log"; : > "$LOG_SC"
out=$(env PATH="$STUB_ALL" XDG_RUNTIME_DIR="$WORK" STUB_SYSTEMCTL_LOG="$LOG_SC" \
  STUB_JOURNAL_TOKEN="$FAKE_TOKEN" "$TARGET" -y --restart --mask 2>&1); rc=$?
if [ "$rc" -eq 0 ] && grep -q '^--user restart dsh-web$' "$LOG_SC" \
  && printf '%s' "$out" | grep -q 'restarting dsh-web (token rotates)' \
  && printf '%s' "$out" | grep -q 'DeepSeek Harness WebUI (test-host:3080)'; then
  ok "-y --restart calls systemctl restart and prints links"
else
  bad "-y --restart (rc=$rc)"
fi

# --- inactive service starts automatically in default mode ---
LOG_SC="$WORK/start.log"; : > "$LOG_SC"
out=$(env PATH="$STUB_ALL" XDG_RUNTIME_DIR="$WORK" STUB_SYSTEMCTL_LOG="$LOG_SC" \
  STUB_SYSTEMCTL_STATE=inactive STUB_JOURNAL_TOKEN="$FAKE_TOKEN" \
  "$TARGET" --mask 2>&1); rc=$?
if [ "$rc" -eq 0 ] && grep -q '^--user start dsh-web$' "$LOG_SC" \
  && printf '%s' "$out" | grep -q 'starting dsh-web'; then
  ok "inactive service starts automatically in default mode"
else
  bad "inactive service start (rc=$rc)"
fi

exit "$fail"