#!/usr/bin/env bash
# dsh-update regression tests using PATH stubs and temporary state directories only.
# No real dsh/npm/curl/systemctl/sudo invocations, no network, no modifications to ~/.dsh or ~/.local.
set -u

SRC=$(cd "$(dirname "$0")/.." && pwd)
TARGET=${DSH_UPDATE_BIN:-$SRC/bin/dsh-update}
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/dsh-update-test.XXXXXX")
trap 'chmod -R u+w "$ROOT" 2>/dev/null || true; rm -rf "$ROOT"' EXIT

ORIG_PATH=$PATH
ORIG_RM=$(command -v rm)
STUB="$ROOT/stub"
TESTHOME="$ROOT/home"
MINBIN="$ROOT/minbin"
NOSUDO="$ROOT/nosudo"
mkdir -p "$STUB" "$TESTHOME" "$MINBIN" "$NOSUDO"
unset SUDO_PASS DSH_PREFIX

fail=0
ok()  { printf 'ok   %s\n' "$*"; }
bad() { printf 'FAIL %s\n' "$*"; fail=1; }

# ---- stubs -----------------------------------------------------------------
cat > "$STUB/curl" <<'STUB'
#!/usr/bin/env bash
[ -n "${CURL_LOG:-}" ] && printf '%s\n' "$*" >> "$CURL_LOG"
url=""
for a in "$@"; do
    case "$a" in http://*|https://*) url="$a" ;; esac
done
if [ "${STUB_CURL_FAIL:-0}" = 1 ]; then exit 7; fi
case "$url" in
    */@deepseek-ai/dsh)
        latest="${STUB_LATEST:-}"
        next="${STUB_NEXT:-}"
        alpha="${STUB_ALPHA:-}"
        versions=""
        for ver in "$latest" "$next" "$alpha"; do
            [ -n "$ver" ] || continue
            case "$versions" in *"\"$ver\":"*) continue ;; esac
            [ -n "$versions" ] && versions="$versions,"
            versions="$versions\"$ver\":{\"engines\":{\"node\":\">=24.9\"}}"
        done
        if [ -z "$versions" ]; then exit 7; fi
        printf '{"dist-tags":{"latest":"%s","next":"%s","alpha":"%s"},"versions":{%s}}\n' \
            "$latest" "$next" "$alpha" "$versions"
        exit 0
        ;;
esac
exit 7
STUB

cat > "$STUB/npm" <<'STUB'
#!/usr/bin/env bash
[ -n "${NPM_LOG:-}" ] && printf '%s\n' "$*" >> "$NPM_LOG"
if [ "${1:-}" = "config" ] && [ "${2:-}" = "get" ] && [ "${3:-}" = "registry" ]; then
    printf '%s\n' "${STUB_REGISTRY:-https://registry.npmjs.org/}"
    exit 0
fi
if [ "${1:-}" = "install" ]; then
    [ "${STUB_NPM_FAIL:-0}" = 1 ] && exit 1
    pkg=""
    for a in "$@"; do
        case "$a" in @deepseek-ai/dsh@*) pkg="${a#@deepseek-ai/dsh@}" ;; esac
    done
    if [ -n "${DSH_VERSION_FILE:-}" ] && [ -n "$pkg" ]; then
        if [ "${STUB_NPM_WRONG_VERSION:-0}" = 1 ]; then
            printf '0.0.0-wrong\n' > "$DSH_VERSION_FILE"
        else
            printf '%s\n' "$pkg" > "$DSH_VERSION_FILE"
        fi
    fi
    exit 0
fi
exit 1
STUB

cat > "$STUB/sudo" <<'STUB'
#!/usr/bin/env bash
[ -n "${SUDO_LOG:-}" ] && printf '%s\n' "$*" >> "$SUDO_LOG"
saw_s=0
while [ $# -gt 0 ]; do
    case "$1" in
        -S) saw_s=1; shift ;;
        -p) shift 2 ;;
        *) break ;;
    esac
done
if [ "$saw_s" = 1 ] && [ -n "${SUDO_STDIN_LOG:-}" ]; then
    IFS= read -r line || true
    printf '%s\n' "$line" >> "$SUDO_STDIN_LOG"
fi
exec "$@"
STUB

cat > "$STUB/systemctl" <<'STUB'
#!/usr/bin/env bash
[ -n "${SYSTEMCTL_LOG:-}" ] && printf '%s\n' "$*" >> "$SYSTEMCTL_LOG"
while [ $# -gt 0 ]; do
    case "$1" in
        --user) shift ;;
        *) break ;;
    esac
done
cmd="${1:-}"
shift || true
while [ $# -gt 0 ]; do
    case "$1" in
        --quiet) shift ;;
        *) break ;;
    esac
done
state_file="${SYSTEMCTL_STATE:-/nonexistent}"
case "$cmd" in
    is-active)
        [ "$(cat "$state_file" 2>/dev/null || true)" = "active" ] && exit 0 || exit 3
        ;;
    stop)
        [ "${STUB_STOP_FAIL:-0}" = 1 ] && exit 1
        printf 'inactive\n' > "$state_file"
        exit 0
        ;;
    restart)
        if [ "${STUB_RESTART_FAIL:-0}" = 1 ]; then
            printf 'inactive\n' > "$state_file"
            exit 1
        fi
        printf 'active\n' > "$state_file"
        exit 0
        ;;
esac
exit 0
STUB

cat > "$STUB/sleep" <<'STUB'
#!/bin/sh
exit 0
STUB
chmod 755 "$STUB/curl" "$STUB/npm" "$STUB/sudo" "$STUB/systemctl" "$STUB/sleep"

ln -s "$STUB/curl" "$NOSUDO/curl"
ln -s "$STUB/npm" "$NOSUDO/npm"
ln -s "$STUB/systemctl" "$NOSUDO/systemctl"
ln -s "$STUB/sleep" "$NOSUDO/sleep"
for c in bash cat awk rm mkdir mv dirname basename find sort tail head grep tr readlink python3; do
    p=$(command -v "$c" 2>/dev/null || true)
    [ -n "$p" ] && ln -s "$p" "$MINBIN/$c"
done

# ---- per-case setup --------------------------------------------------------
new_case() {
    CASE="$ROOT/case-$1"
    HOME_CASE="$CASE/home"
    PREFIX="$CASE/prefix"
    mkdir -p "$CASE/bin" "$HOME_CASE" "$PREFIX/lib/node_modules/@deepseek-ai/dsh"
    printf '{"name":"@deepseek-ai/dsh"}\n' > "$PREFIX/lib/node_modules/@deepseek-ai/dsh/package.json"

    DSH_LOG="$CASE/dsh.log"
    CURL_LOG="$CASE/curl.log"
    NPM_LOG="$CASE/npm.log"
    SYSTEMCTL_LOG="$CASE/systemctl.log"
    SYSTEMCTL_STATE="$CASE/systemctl.state"
    SUDO_LOG="$CASE/sudo.log"
    SUDO_STDIN="$CASE/sudo.stdin.log"
    VERSION_FILE="$CASE/version"
    : > "$DSH_LOG"; : > "$CURL_LOG"; : > "$NPM_LOG"
    : > "$SYSTEMCTL_LOG"; : > "$SUDO_LOG"; : > "$SUDO_STDIN"
    printf 'inactive\n' > "$SYSTEMCTL_STATE"

    STUB_LATEST=""
    STUB_NEXT=""
    STUB_ALPHA=""
    STUB_CURL_FAIL=0
    STUB_NPM_FAIL=0
    STUB_NPM_WRONG_VERSION=0
    STUB_PLUGIN_FAIL=0
    STUB_DUMP_FAIL=0
    STUB_DUMP_FAIL_PROFILE=""
    STUB_STOP_FAIL=0
    STUB_RESTART_FAIL=0
    STUB_REGISTRY="https://registry.npmjs.org/"
    STUB_DSH_VERSION_OVERRIDE=""
    STUB_PASSWORD=""
    RUN_PATH=""

    cat > "$CASE/bin/dsh" <<EOF
#!/usr/bin/env bash
if [ "\${1:-}" = "--version" ]; then
    if [ -n "\${STUB_DSH_VERSION_OVERRIDE:-}" ]; then
        printf '\n\nDeepSeek Harness v%s\nignored tail\n' "\$STUB_DSH_VERSION_OVERRIDE"
    else
        v="\$(cat "$VERSION_FILE" 2>/dev/null || true)"
        printf '\n\nDeepSeek Harness v%s\nignored tail\n' "\$v"
    fi
    exit 0
fi
printf '%s\n' "\${*:-}" >> "$DSH_LOG"
if [ "\${1:-}" = "plugin" ] && [ "\${STUB_PLUGIN_FAIL:-0}" = 1 ]; then exit 1; fi
if [ "\${1:-}" = "--profile" ] && [ "\${3:-}" = "--dump-config" ]; then
    if [ "\${STUB_DUMP_FAIL:-0}" = 1 ]; then exit 1; fi
    if [ -n "\${STUB_DUMP_FAIL_PROFILE:-}" ] && [ "\${2:-}" = "\$STUB_DUMP_FAIL_PROFILE" ]; then exit 1; fi
fi
exit 0
EOF
    chmod 755 "$CASE/bin/dsh"
}

fake_version() { printf '%s\n' "$1" > "$VERSION_FILE"; }
add_profile() {
    mkdir -p "$HOME_CASE/.dsh/profiles/$1"
    printf '{}\n' > "$HOME_CASE/.dsh/profiles/$1/package.json"
}
hold_content() { tr -d '[:space:]' < "$HOME_CASE/.dsh/update-hold" 2>/dev/null || true; }

run_dsh() {
    local p="${RUN_PATH:-}"
    if [ -z "$p" ]; then p="$CASE/bin:$STUB:$ORIG_PATH"; fi
    env HOME="$HOME_CASE" DSH_PREFIX="$PREFIX" PATH="$p" \
        DSH_LOG="$DSH_LOG" CURL_LOG="$CURL_LOG" NPM_LOG="$NPM_LOG" \
        SYSTEMCTL_LOG="$SYSTEMCTL_LOG" SYSTEMCTL_STATE="$SYSTEMCTL_STATE" \
        SUDO_LOG="$SUDO_LOG" SUDO_STDIN_LOG="$SUDO_STDIN" DSH_VERSION_FILE="$VERSION_FILE" \
        STUB_DSH_VERSION_OVERRIDE="${STUB_DSH_VERSION_OVERRIDE:-}" \
        STUB_CURL_FAIL="${STUB_CURL_FAIL:-0}" \
        STUB_LATEST="${STUB_LATEST:-}" STUB_NEXT="${STUB_NEXT:-}" STUB_ALPHA="${STUB_ALPHA:-}" \
        STUB_REGISTRY="${STUB_REGISTRY:-https://registry.npmjs.org/}" \
        STUB_NPM_FAIL="${STUB_NPM_FAIL:-0}" STUB_NPM_WRONG_VERSION="${STUB_NPM_WRONG_VERSION:-0}" \
        STUB_PLUGIN_FAIL="${STUB_PLUGIN_FAIL:-0}" \
        STUB_DUMP_FAIL="${STUB_DUMP_FAIL:-0}" STUB_DUMP_FAIL_PROFILE="${STUB_DUMP_FAIL_PROFILE:-}" \
        STUB_STOP_FAIL="${STUB_STOP_FAIL:-0}" STUB_RESTART_FAIL="${STUB_RESTART_FAIL:-0}" \
        SUDO_PASS="${STUB_PASSWORD:-}" \
        "$TARGET" "$@"
}

clear_logs() {
    : > "$DSH_LOG"; : > "$CURL_LOG"; : > "$NPM_LOG"
    : > "$SYSTEMCTL_LOG"; : > "$SUDO_LOG"; : > "$SUDO_STDIN"
}

# 1. help content
out=$("$TARGET" --help 2>&1); rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q '^Usage:' \
    && printf '%s' "$out" | grep -q 'dsh-update hold' \
    && printf '%s' "$out" | grep -q 'dsh-update unhold' \
    && printf '%s' "$out" | grep -q '\-\-check, -n' \
    && printf '%s' "$out" | grep -q '\-\-restart' \
    && printf '%s' "$out" | grep -q '\-\-skip-plugins' \
    && printf '%s' "$out" | grep -q '\-\-tag <t>' \
    && printf '%s' "$out" | grep -q '\-\-force' \
    && printf '%s' "$out" | grep -q '~/.dsh/update-hold' \
    && printf '%s' "$out" | grep -q '^Exit status:'; then
    ok "help lists usage, flags, hold/unhold, state file, and exit status"
else
    bad "help output incomplete (rc=$rc)"
fi
out=$("$TARGET" -h 2>&1); rc=$?
[ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q '^Usage:' && ok "-h shows help" || bad "-h rc=$rc"

# 2. bad arguments: stderr usage and rc 2, stdout empty
bad_args_case() {
    local name="$1"; shift
    "$TARGET" "$@" > "$CASE/stdout" 2> "$CASE/stderr"; rc=$?
    if [ "$rc" -eq 2 ] && [ ! -s "$CASE/stdout" ] \
        && grep -q '^Usage:' "$CASE/stderr" && grep -q "$name" "$CASE/stderr"; then
        ok "invalid arguments ($*): usage on stderr, rc 2"
    else
        bad "invalid arguments ($*): rc=$rc stderr=$(tr '\n' ' ' < "$CASE/stderr")"
    fi
}
new_case args
bad_args_case 'Unknown argument: bogus' bogus
bad_args_case 'Option --tag requires a value' --tag
bad_args_case 'Too many arguments' hold extra
bad_args_case 'Too many arguments' unhold extra
bad_args_case 'Too many arguments' --help extra
bad_args_case 'Unknown argument: extra' --check extra
bad_args_case 'Unknown argument: hold' --check hold

# 3. --check / -n: no install, no stop/restart, no plugin/verify calls
new_case check
add_profile web
fake_version 2.5.1
STUB_LATEST=9.9.9
printf 'active\n' > "$SYSTEMCTL_STATE"
out=$(run_dsh --check 2>&1); rc=$?
if [ "$rc" -eq 0 ] \
    && grep -q 'DSH will update: 2.5.1 -> 9.9.9' <<<"$out" \
    && ! grep -q '^install' "$NPM_LOG" && ! grep -q 'stop\|restart' "$SYSTEMCTL_LOG" \
    && [ ! -s "$DSH_LOG" ] && [ "$(cat "$VERSION_FILE")" = "2.5.1" ] \
    && [ ! -e "$HOME_CASE/.dsh/update-hold" ]; then
    ok "--check reports planned update without install, stop/restart, or side effects"
else
    bad "--check rc=$rc"
    printf '%s\n' "$out"
fi
clear_logs
STUB_LATEST=2.5.1
out=$(run_dsh -n 2>&1); rc=$?
if [ "$rc" -eq 0 ] && grep -q 'DSH already up to date (2.5.1)' <<<"$out" \
    && ! grep -q '^install' "$NPM_LOG" && ! grep -q 'stop\|restart' "$SYSTEMCTL_LOG" \
    && [ ! -s "$DSH_LOG" ]; then
    ok "-n reports up-to-date without installing or stopping service"
else
    bad "-n rc=$rc"
    printf '%s\n' "$out"
fi

# 4. default up-to-date path: registry checked, plugins update, profile verified
new_case uptodate
add_profile web
fake_version 2.5.1
STUB_LATEST=2.5.1
out=$(run_dsh 2>&1); rc=$?
if [ "$rc" -eq 0 ] && grep -q 'DSH already up to date (2.5.1)' <<<"$out" \
    && grep -q '@deepseek-ai/dsh' "$CURL_LOG" && ! grep -q '^install' "$NPM_LOG" \
    && grep -q '^plugin --profile web update$' "$DSH_LOG" \
    && grep -q '^--profile web --dump-config$' "$DSH_LOG" \
    && [ ! -e "$HOME_CASE/.dsh/update-hold" ]; then
    ok "default up-to-date path updates plugins and validates profiles"
else
    bad "up-to-date rc=$rc"
    printf '%s\n' "$out"
fi

# 5. update path: stop, install, verify version, update plugins, validate, restart
new_case update
add_profile web
fake_version 2.4.0
STUB_LATEST=2.5.1
printf 'active\n' > "$SYSTEMCTL_STATE"
out=$(run_dsh 2>&1); rc=$?
if [ "$rc" -eq 0 ] && [ "$(cat "$VERSION_FILE")" = "2.5.1" ] \
    && grep -q 'DSH updated -> 2.5.1' <<<"$out" \
    && grep -q '^install -g --prefix ' "$NPM_LOG" && grep -q '@deepseek-ai/dsh@2.5.1' "$NPM_LOG" \
    && grep -q -- '--user stop dsh-web' "$SYSTEMCTL_LOG" \
    && grep -q -- '--user restart dsh-web' "$SYSTEMCTL_LOG" \
    && grep -q '^plugin --profile web update$' "$DSH_LOG" \
    && grep -q '^--profile web --dump-config$' "$DSH_LOG" \
    && [ "$(cat "$SYSTEMCTL_STATE")" = "active" ]; then
    ok "update installs verified version, stops/restarts dsh-web, updates plugins"
else
    bad "update rc=$rc version=$(cat "$VERSION_FILE")"
    printf '%s\n' "$out"
fi

# 6. --force reinstalls same version
new_case force
fake_version 2.5.1
STUB_LATEST=2.5.1
out=$(run_dsh --force 2>&1); rc=$?
if [ "$rc" -eq 0 ] && grep -q 'DSH will update: 2.5.1 -> 2.5.1' <<<"$out" \
    && grep -q '^install .*@deepseek-ai/dsh@2.5.1' "$NPM_LOG" \
    && grep -q 'DSH updated -> 2.5.1' <<<"$out"; then
    ok "--force reinstalls the current version"
else
    bad "--force rc=$rc"
    printf '%s\n' "$out"
fi

# 7. --tag next selects the requested dist-tag
new_case tagnext
fake_version 2.5.1
STUB_LATEST=2.5.1
STUB_NEXT=2.6.0
STUB_ALPHA=2.7.0-alpha
out=$(run_dsh --tag next 2>&1); rc=$?
if [ "$rc" -eq 0 ] && [ "$(cat "$VERSION_FILE")" = "2.6.0" ] \
    && grep -q '@deepseek-ai/dsh@2.6.0' "$NPM_LOG" \
    && grep -q 'DSH updated -> 2.6.0' <<<"$out"; then
    ok "--tag selects requested dist-tag version"
else
    bad "--tag next rc=$rc"
    printf '%s\n' "$out"
fi

# 8. --skip-plugins skips plugin update but still validates profiles
new_case skipplugins
add_profile web
fake_version 2.5.1
STUB_LATEST=2.5.1
out=$(run_dsh --skip-plugins 2>&1); rc=$?
if [ "$rc" -eq 0 ] && ! grep -q '^plugin ' "$DSH_LOG" \
    && grep -q '^--profile web --dump-config$' "$DSH_LOG"; then
    ok "--skip-plugins skips plugin update and still validates profiles"
else
    bad "--skip-plugins rc=$rc"
    printf '%s\n' "$out"
fi

# 9. hold/unhold idempotency, held skip, held --check, held --force, unhold resumes
new_case hold
add_profile web
fake_version 2.5.1
out=$(run_dsh hold 2>&1); rc1=$?
out2=$(run_dsh hold 2>&1); rc2=$?
if [ "$rc1" -eq 0 ] && [ "$rc2" -eq 0 ] && [ "$(hold_content)" = "2.5.1" ] \
    && grep -q "Holding DSH 2.5.1 (hold file: $HOME_CASE/.dsh/update-hold)" <<<"$out" \
    && grep -q 'Already holding DSH 2.5.1' <<<"$out2"; then
    ok "hold records active version and is idempotent"
else
    bad "hold rc1=$rc1 rc2=$rc2 content=$(hold_content)"
fi

clear_logs
STUB_LATEST=9.9.9
printf 'active\n' > "$SYSTEMCTL_STATE"
out=$(run_dsh 2>&1); rc=$?
if [ "$rc" -eq 0 ] && [ "$(cat "$VERSION_FILE")" = "2.5.1" ] \
    && grep -q 'DSH update skipped: held at DSH 2.5.1' <<<"$out" \
    && [ ! -s "$CURL_LOG" ] && [ ! -s "$NPM_LOG" ] \
    && grep -q '^plugin --profile web update$' "$DSH_LOG" \
    && grep -q '^--profile web --dump-config$' "$DSH_LOG" \
    && ! grep -q 'stop\|restart' "$SYSTEMCTL_LOG" \
    && ! grep -q 'use the new version' <<<"$out"; then
    ok "held update skips registry/npm and updates plugins/validates profiles"
else
    bad "held update rc=$rc"
    printf '%s\n' "$out"
fi

clear_logs
out=$(run_dsh --check 2>&1); rc=$?
if [ "$rc" -eq 0 ] && grep -q 'DSH update skipped: held at DSH 2.5.1' <<<"$out" \
    && grep -q -- '--check: nothing installed' <<<"$out" \
    && [ ! -s "$CURL_LOG" ] && [ ! -s "$NPM_LOG" ] && [ ! -s "$DSH_LOG" ]; then
    ok "held --check reports held and skipped upgrade with no side effects"
else
    bad "held --check rc=$rc"
    printf '%s\n' "$out"
fi

clear_logs
out=$(run_dsh --force 2>&1); rc=$?
if [ "$rc" -eq 0 ] && [ "$(cat "$VERSION_FILE")" = "2.5.1" ] \
    && grep -q 'DSH update skipped: held at DSH 2.5.1' <<<"$out" \
    && [ ! -s "$CURL_LOG" ] && [ ! -s "$NPM_LOG" ]; then
    ok "--force does not bypass hold"
else
    bad "held --force rc=$rc"
    printf '%s\n' "$out"
fi

out=$(run_dsh unhold 2>&1); rc1=$?
out2=$(run_dsh unhold 2>&1); rc2=$?
if [ "$rc1" -eq 0 ] && [ "$rc2" -eq 0 ] && [ ! -e "$HOME_CASE/.dsh/update-hold" ] \
    && grep -q 'Not held' <<<"$out2"; then
    ok "unhold removes hold and is idempotent"
else
    bad "unhold rc1=$rc1 rc2=$rc2"
fi

clear_logs
printf 'inactive\n' > "$SYSTEMCTL_STATE"
STUB_LATEST=9.9.9
out=$(run_dsh 2>&1); rc=$?
if [ "$rc" -eq 0 ] && [ "$(cat "$VERSION_FILE")" = "9.9.9" ] \
    && grep -q '@deepseek-ai/dsh' "$CURL_LOG" \
    && grep -q '^install .*@deepseek-ai/dsh@9.9.9' "$NPM_LOG" \
    && grep -q 'DSH updated -> 9.9.9' <<<"$out"; then
    ok "unhold resumes registry lookup and update"
else
    bad "unhold resume rc=$rc version=$(cat "$VERSION_FILE")"
    printf '%s\n' "$out"
fi

# 10. hold mismatch: warn, rewrite hold to active, keep current version, skip registry/npm
new_case mismatch
add_profile web
fake_version 2.5.1
mkdir -p "$HOME_CASE/.dsh"
printf '2.4.0\n' > "$HOME_CASE/.dsh/update-hold"
STUB_LATEST=9.9.9
out=$(run_dsh 2>&1); rc=$?
if [ "$rc" -eq 0 ] && [ "$(cat "$VERSION_FILE")" = "2.5.1" ] \
    && [ "$(hold_content)" = "2.5.1" ] \
    && grep -q 'Active DSH version 2.5.1 differs from held version 2.4.0' <<<"$out" \
    && grep -q 'Hold updated to 2.5.1' <<<"$out" \
    && [ ! -s "$CURL_LOG" ] && [ ! -s "$NPM_LOG" ] \
    && grep -q '^plugin --profile web update$' "$DSH_LOG"; then
    ok "hold mismatch warns, updates hold to active version, keeps current version"
else
    bad "hold mismatch rc=$rc hold=$(hold_content)"
    printf '%s\n' "$out"
fi

# 11. hold mismatch under --check warns without rewriting hold
new_case mismatchcheck
fake_version 2.5.1
mkdir -p "$HOME_CASE/.dsh"
printf '2.4.0\n' > "$HOME_CASE/.dsh/update-hold"
STUB_LATEST=9.9.9
out=$(run_dsh --check 2>&1); rc=$?
if [ "$rc" -eq 0 ] && [ "$(hold_content)" = "2.4.0" ] \
    && grep -q 'differs from held version 2.4.0' <<<"$out" \
    && grep -q -- '--check would update the hold to 2.5.1' <<<"$out" \
    && [ ! -s "$CURL_LOG" ] && [ ! -s "$NPM_LOG" ] && [ ! -s "$DSH_LOG" ]; then
    ok "hold mismatch under --check warns without modifying hold file"
else
    bad "hold mismatch --check rc=$rc hold=$(hold_content)"
    printf '%s\n' "$out"
fi

# 12. invalid hold file warns and is ignored (update proceeds)
new_case invalidhold
add_profile web
fake_version 2.5.1
mkdir -p "$HOME_CASE/.dsh"
printf 'garbage\n' > "$HOME_CASE/.dsh/update-hold"
STUB_LATEST=9.9.9
out=$(run_dsh 2>&1); rc=$?
if [ "$rc" -eq 0 ] && grep -q 'empty or invalid; ignoring it (not held)' <<<"$out" \
    && grep -q 'DSH updated -> 9.9.9' <<<"$out" \
    && grep -q '^install .*@deepseek-ai/dsh@9.9.9' "$NPM_LOG"; then
    ok "invalid hold file warns and is ignored"
else
    bad "invalid hold rc=$rc"
    printf '%s\n' "$out"
fi

# 13. hold rejects an unrecognized active version
new_case badhold
fake_version 2.5.1
STUB_DSH_VERSION_OVERRIDE="garbage"
out=$(run_dsh hold 2>&1); rc=$?
if [ "$rc" -eq 1 ] && [ ! -e "$HOME_CASE/.dsh/update-hold" ] \
    && grep -q 'Cannot determine the active DSH version' <<<"$out"; then
    ok "hold rejects an unrecognized active version with rc 1"
else
    bad "bad hold rc=$rc"
    printf '%s\n' "$out"
fi

# 14. npm failure returns rc 1 even without --skip-plugins; plugins/verification still run
new_case npmfail
add_profile web
fake_version 2.4.0
STUB_LATEST=2.5.1
STUB_NPM_FAIL=1
out=$(run_dsh 2>&1); rc=$?
if [ "$rc" -eq 1 ] && [ "$(cat "$VERSION_FILE")" = "2.4.0" ] \
    && grep -q 'DSH update failed (npm rc=1, got 2.4.0, expected 2.5.1)' <<<"$out" \
    && grep -q '^plugin --profile web update$' "$DSH_LOG" \
    && grep -q '^--profile web --dump-config$' "$DSH_LOG" \
    && grep -q 'Done with errors' <<<"$out"; then
    ok "npm failure returns rc 1, still updates plugins and validates profiles"
else
    bad "npm fail rc=$rc"
    printf '%s\n' "$out"
fi

# 15. version verification failure returns rc 1 even without --skip-plugins
new_case versionmismatch
add_profile web
fake_version 2.4.0
STUB_LATEST=2.5.1
STUB_NPM_WRONG_VERSION=1
out=$(run_dsh 2>&1); rc=$?
if [ "$rc" -eq 1 ] \
    && grep -q 'DSH update failed (npm rc=0, got 0.0.0-wrong, expected 2.5.1)' <<<"$out" \
    && grep -q '^plugin --profile web update$' "$DSH_LOG" \
    && grep -q '^--profile web --dump-config$' "$DSH_LOG"; then
    ok "version mismatch returns rc 1, still updates plugins and validates profiles"
else
    bad "version mismatch rc=$rc"
    printf '%s\n' "$out"
fi

# 16. plugin update failure returns rc 1; profile validation still runs
new_case pluginfail
add_profile web
fake_version 2.5.1
STUB_LATEST=2.5.1
STUB_PLUGIN_FAIL=1
out=$(run_dsh 2>&1); rc=$?
if [ "$rc" -eq 1 ] && grep -q 'profile \[web\] pnpm update failed' <<<"$out" \
    && grep -q '^--profile web --dump-config$' "$DSH_LOG" \
    && grep -q 'Done with errors' <<<"$out"; then
    ok "plugin update failure returns rc 1, profile validation still runs"
else
    bad "plugin update failure rc=$rc"
    printf '%s\n' "$out"
fi

# 17. --dump-config failure returns rc 1
new_case dumpfail
add_profile web
fake_version 2.5.1
STUB_LATEST=2.5.1
STUB_DUMP_FAIL=1
out=$(run_dsh 2>&1); rc=$?
if [ "$rc" -eq 1 ] && grep -q 'profile \[web\] --dump-config failed' <<<"$out" \
    && grep -q '^plugin --profile web update$' "$DSH_LOG"; then
    ok "--dump-config failure returns rc 1"
else
    bad "dump-config failure rc=$rc"
    printf '%s\n' "$out"
fi

# 18. registry failure returns rc 1; plugins/verification still run
new_case regfail
add_profile web
fake_version 2.5.1
STUB_CURL_FAIL=1
out=$(run_dsh 2>&1); rc=$?
if [ "$rc" -eq 1 ] && grep -q 'neither registry returned a valid latest version' <<<"$out" \
    && ! grep -q '^install' "$NPM_LOG" \
    && grep -q '^plugin --profile web update$' "$DSH_LOG" \
    && grep -q '^--profile web --dump-config$' "$DSH_LOG"; then
    ok "registry failure returns rc 1, still updates plugins and validates profiles"
else
    bad "registry failure rc=$rc"
    printf '%s\n' "$out"
fi

# 19. registry metadata with invalid version is ignored; rc 1
new_case badmeta
fake_version 2.5.1
STUB_LATEST="not-a-version"
out=$(run_dsh 2>&1); rc=$?
if [ "$rc" -eq 1 ] && grep -q 'neither registry returned a valid latest version' <<<"$out" \
    && ! grep -q '^install' "$NPM_LOG" && grep -q '@deepseek-ai/dsh' "$CURL_LOG"; then
    ok "registry metadata with invalid version is rejected"
else
    bad "bad metadata rc=$rc"
    printf '%s\n' "$out"
fi

# 20. --check registry failure returns rc 1 and no side effects
new_case regfailcheck
fake_version 2.5.1
STUB_CURL_FAIL=1
out=$(run_dsh --check 2>&1); rc=$?
if [ "$rc" -eq 1 ] && grep -q 'neither registry returned a valid latest version' <<<"$out" \
    && grep -q -- '--check: nothing installed' <<<"$out" \
    && ! grep -q '^install' "$NPM_LOG" && [ ! -s "$SYSTEMCTL_LOG" ] && [ ! -s "$DSH_LOG" ]; then
    ok "--check registry failure returns rc 1 without installing or stopping service"
else
    bad "--check registry failure rc=$rc"
    printf '%s\n' "$out"
fi

# 21. stale temp directory cleanup succeeds
new_case staleok
fake_version 2.4.0
STUB_LATEST=2.5.1
mkdir -p "$PREFIX/lib/node_modules/@deepseek-ai/.dsh-stale1"
out=$(run_dsh 2>&1); rc=$?
if [ "$rc" -eq 0 ] && [ ! -e "$PREFIX/lib/node_modules/@deepseek-ai/.dsh-stale1" ] \
    && grep -q 'removing stale npm temp directory' <<<"$out" \
    && [ "$(cat "$VERSION_FILE")" = "2.5.1" ]; then
    ok "stale .dsh-* temp directory is removed on update"
else
    bad "stale cleanup rc=$rc"
    printf '%s\n' "$out"
fi

# 22. stale temp directory cleanup failure warns (not silent)
new_case stalefail
fake_version 2.4.0
STUB_LATEST=2.5.1
mkdir -p "$PREFIX/lib/node_modules/@deepseek-ai/.dsh-stale2"
cat > "$CASE/bin/rm" <<STUB
#!/usr/bin/env bash
for a in "\$@"; do
    case "\$a" in */.dsh-*) exit 1 ;; esac
done
exec "$ORIG_RM" "\$@"
STUB
chmod 755 "$CASE/bin/rm"
out=$(run_dsh 2>&1); rc=$?
if [ "$rc" -eq 0 ] && [ -d "$PREFIX/lib/node_modules/@deepseek-ai/.dsh-stale2" ] \
    && grep -q 'failed to remove stale npm temp directory' <<<"$out" \
    && [ "$(cat "$VERSION_FILE")" = "2.5.1" ]; then
    ok "stale .dsh-* cleanup failure warns and does not silently ignore"
else
    bad "stale cleanup failure rc=$rc"
    printf '%s\n' "$out"
fi

# 23. unwritable prefix uses sudo, passes SUDO_PASS via stdin only, never prints it
new_case sudo
fake_version 2.4.0
STUB_LATEST=2.5.1
STUB_PASSWORD="dummy-pass"
chmod 555 "$PREFIX/lib/node_modules"
out=$(run_dsh 2>&1); rc=$?
chmod 755 "$PREFIX/lib/node_modules"
if [ "$rc" -eq 0 ] && [ "$(cat "$VERSION_FILE")" = "2.5.1" ] \
    && grep -q -- '-S -p' "$SUDO_LOG" && grep -q 'npm install -g' "$SUDO_LOG" \
    && [ "$(tr -d '[:space:]' < "$SUDO_STDIN")" = "dummy-pass" ] \
    && ! grep -q 'dummy-pass' <<<"$out"; then
    ok "unwritable prefix uses sudo; SUDO_PASS is stdin-only and not printed"
else
    bad "sudo branch rc=$rc"
    printf '%s\n' "$out"
fi

# 24. missing sudo gives a clear error and returns rc 1
new_case missingsudo
fake_version 2.4.0
STUB_LATEST=2.5.1
chmod 555 "$PREFIX/lib/node_modules"
RUN_PATH="$CASE/bin:$NOSUDO:$MINBIN"
out=$(run_dsh 2>&1); rc=$?
chmod 755 "$PREFIX/lib/node_modules"
if [ "$rc" -eq 1 ] && ! grep -q '^install' "$NPM_LOG" \
    && [ "$(cat "$VERSION_FILE")" = "2.4.0" ] \
    && grep -q 'sudo is required to write the install prefix but is not available' <<<"$out"; then
    ok "missing sudo gives a clear error and rc 1"
else
    bad "missing sudo rc=$rc"
    printf '%s\n' "$out"
fi

# 25. --restart restarts even on an up-to-date host; restart failure returns rc 1
new_case restart
fake_version 2.5.1
STUB_LATEST=2.5.1
out=$(run_dsh --restart 2>&1); rc=$?
if [ "$rc" -eq 0 ] && grep -q -- '--user restart dsh-web' "$SYSTEMCTL_LOG" \
    && [ "$(cat "$SYSTEMCTL_STATE")" = "active" ] \
    && grep -q 'Restarting dsh-web.service' <<<"$out"; then
    ok "--restart restarts dsh-web when requested"
else
    bad "--restart rc=$rc"
    printf '%s\n' "$out"
fi
clear_logs
printf 'inactive\n' > "$SYSTEMCTL_STATE"
STUB_RESTART_FAIL=1
out=$(run_dsh --restart 2>&1); rc=$?
if [ "$rc" -eq 1 ] && grep -q 'Failed to restart dsh-web.service' <<<"$out" \
    && grep -q 'Done with errors' <<<"$out"; then
    ok "restart failure returns rc 1"
else
    bad "restart failure rc=$rc"
    printf '%s\n' "$out"
fi

exit "$fail"