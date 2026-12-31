#!/usr/bin/env bash
# oc-update regression tests using PATH stubs and temporary state directories only.
# No real opencode invocations, no network, no modifications to ~/.agent-oc.
set -u

SRC=$(cd "$(dirname "$0")/.." && pwd)
TARGET=${OC_UPDATE_BIN:-$SRC/bin/oc-update}
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/oc-update-test.XXXXXX")
trap 'rm -rf "$ROOT"' EXIT

ORIG_PATH=$PATH
STUB="$ROOT/stub"
TESTHOME="$ROOT/home"
mkdir -p "$STUB" "$TESTHOME"
unset SUDO_PASS

fail=0
ok()  { printf 'ok   %s\n' "$*"; }
bad() { printf 'FAIL %s\n' "$*"; fail=1; }

cat > "$STUB/curl" <<'STUB'
#!/usr/bin/env bash
[ -n "${CURL_LOG:-}" ] && printf '%s\n' "$*" >> "$CURL_LOG"
out=""; url=""
while [ $# -gt 0 ]; do
    case "$1" in
        -o) out="$2"; shift 2 ;;
        -*) shift ;;
        *) url="$1"; shift ;;
    esac
done
if [ "${STUB_CURL_FAIL:-0}" = 1 ]; then exit 7; fi
case "$url" in
    *update/api/latest*)
        if [ -n "${STUB_LATEST:-}" ]; then
            printf '{"version":"%s","metadata":{"package":"@opencode/cli"}}\n' "$STUB_LATEST"
            exit 0
        fi
        exit 7
        ;;
    *registry.npmjs.org*)
        if [ -n "$out" ] && [ -n "${STUB_TGZ:-}" ]; then
            cp -f "$STUB_TGZ" "$out"
            exit 0
        fi
        exit 7
        ;;
esac
exit 7
STUB

cat > "$STUB/sudo" <<'STUB'
#!/usr/bin/env bash
[ -n "${SUDO_LOG:-}" ] && printf '%s\n' "$*" >> "$SUDO_LOG"
if [ -n "${STUB_SUDO_CHMOD_DIR:-}" ] && [ -d "$STUB_SUDO_CHMOD_DIR" ]; then
    chmod -R u+w "$STUB_SUDO_CHMOD_DIR" 2>/dev/null || true
fi
while [ $# -gt 0 ]; do
    case "$1" in
        -S) shift ;;
        -p) shift 2 ;;
        *) break ;;
    esac
done
exec "$@"
STUB

cat > "$STUB/npm" <<'STUB'
#!/usr/bin/env bash
[ -n "${NPM_LOG:-}" ] && printf '%s\n' "$*" >> "$NPM_LOG"
if [ "${STUB_NPM_FAIL:-0}" = 1 ]; then exit 1; fi
prefix=""; ver=""
while [ $# -gt 0 ]; do
    case "$1" in
        --prefix) prefix="$2"; shift 2 ;;
        @opencode/cli@*) ver="${1#@opencode/cli@}"; shift ;;
        *) shift ;;
    esac
done
if [ -z "$prefix" ] || [ -z "$ver" ]; then exit 1; fi
[ -n "${STUB_NPM_INSTALLED_VERSION:-}" ] && ver="$STUB_NPM_INSTALLED_VERSION"
d="$prefix/node_modules/@opencode/cli/bin"
mkdir -p "$d" || exit 1
cat > "$d/opencode.exe" <<EOF
#!/usr/bin/env bash
if [ "\${1:-}" = "--version" ]; then
  printf 'opencode v$ver\n'
  exit 0
fi
printf '%s\n' "\${*:-}" >> ${NPM_CALL_LOG:-/dev/null}
exit 0
EOF
chmod 755 "$d/opencode.exe"
STUB
chmod 755 "$STUB/curl" "$STUB/sudo" "$STUB/npm"

fake_opencode() {
    local path="$1" version="$2" call_log="$3"
    mkdir -p "$(dirname "$path")"
    {
        printf '#!/usr/bin/env bash\n'
        printf 'if [ "${1:-}" = "--version" ]; then\n'
        printf '  printf "opencode v%s\\n"\n' "$version"
        printf '  exit 0\n'
        printf 'fi\n'
        printf 'printf "%%s\\n" "${*:-}" >> %q\n' "$call_log"
        printf 'exit 0\n'
    } > "$path"
    chmod 755 "$path"
}

new_case() {
    CASE="$ROOT/case-$1"
    CASE_HOME="$CASE/home"
    WORK="$CASE/work"
    BIN="$CASE/opencode"
    CALL_LOG="$CASE/calls.log"
    CURL_LOG="$CASE/curl.log"
    NPM_LOG="$CASE/npm.log"
    PATCH_LOG="$CASE/patch.log"
    SUDO_LOG="$CASE/sudo.log"
    NPM_OVERRIDE="$CASE/no-npm-global"
    NPM_PREFIX=""
    NPM_GLOBAL_DIR=""
    TEST_PATH_EXTRA=""
    TEST_PATH_ONLY=""
    NO_OC_BIN=""
    mkdir -p "$CASE/bin" "$CASE_HOME" "$WORK"
    ln -s "$BIN" "$CASE/bin/opencode"
    : > "$CALL_LOG"
    : > "$CURL_LOG"
    : > "$NPM_LOG"
    cat > "$WORK/patch-supermemory-timeout.py" <<PY
with open("$PATCH_LOG", "a") as f:
    f.write("called\n")
PY
    STUB_LATEST=""
    STUB_CURL_FAIL=0
    STUB_TGZ=""
    STUB_NPM_INSTALLED_VERSION=""
    STUB_SUDO_CHMOD_DIR=""
}

new_npm_case() {
    new_case "$1"
    NPM_PREFIX="$CASE/npmroot"
    NPM_GLOBAL_DIR="$NPM_PREFIX/node_modules/@opencode/cli"
    NPM_OVERRIDE="$NPM_GLOBAL_DIR"
    BIN="$NPM_GLOBAL_DIR/bin/opencode.exe"
    fake_opencode "$BIN" 2.5.1 "$CALL_LOG"
    ln -sfn "$BIN" "$CASE/bin/opencode"
}

run_oc() {
    local args=(-u SUDO_PASS -u OC_NPM_PREFIX)
    if [ -z "${NO_OC_BIN:-}" ]; then
        args+=("OC_BIN=$BIN")
    fi
    local path="$CASE/bin:$STUB:$ORIG_PATH"
    if [ -n "${TEST_PATH_ONLY:-}" ]; then
        path="$TEST_PATH_ONLY:$CASE/bin:$STUB:/usr/bin:/bin"
    elif [ -n "${TEST_PATH_EXTRA:-}" ]; then
        path="$TEST_PATH_EXTRA:$CASE/bin:$STUB:$ORIG_PATH"
    fi
    args+=(
        "HOME=$CASE_HOME" "OC_UPDATE_WORK=$WORK"
        "OC_NPM_GLOBAL_DIR=${NPM_OVERRIDE:-$ROOT/no-npm-global}"
        "PATH=$path"
        "CURL_LOG=$CURL_LOG" "NPM_LOG=$NPM_LOG" "PATCH_LOG=$PATCH_LOG" "SUDO_LOG=$SUDO_LOG"
        "NPM_CALL_LOG=$CALL_LOG"
        "STUB_LATEST=${STUB_LATEST:-}" "STUB_CURL_FAIL=${STUB_CURL_FAIL:-0}" "STUB_TGZ=${STUB_TGZ:-}"
        "STUB_NPM_INSTALLED_VERSION=${STUB_NPM_INSTALLED_VERSION:-}"
        "STUB_SUDO_CHMOD_DIR=${STUB_SUDO_CHMOD_DIR:-}"
    )
    env "${args[@]}" "$TARGET" "$@"
}

make_tgz() {
    local version="$1" out="$2" pkgdir log
    pkgdir="$CASE/pkg-$version"
    log="$CASE/pkg-calls.log"
    rm -rf "$pkgdir"
    mkdir -p "$pkgdir/package/bin"
    fake_opencode "$pkgdir/package/bin/opencode" "$version" "$log"
    tar -czf "$out" -C "$pkgdir" package
}

# 1. help includes usage, hold/unhold, state file, and exit status
out=$("$TARGET" --help 2>&1); rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q '^Usage:' \
    && printf '%s' "$out" | grep -q 'oc-update hold' \
    && printf '%s' "$out" | grep -q 'oc-update unhold' \
    && printf '%s' "$out" | grep -q '~/.agent-oc/hold' \
    && printf '%s' "$out" | grep -q '^Exit status:'; then
    ok "help lists usage, hold/unhold, state file, and exit status"
else
    bad "help output incomplete (rc=$rc)"
fi

# 2. unknown / excess arguments fail with usage and rc 2
out=$("$TARGET" bogus 2>&1); rc=$?
if [ "$rc" -eq 2 ] && printf '%s' "$out" | grep -q 'Unknown argument: bogus' \
    && printf '%s' "$out" | grep -q '^Usage:'; then
    ok "unknown argument rejected with usage and rc 2"
else
    bad "unknown argument handling rc=$rc"
fi
out=$("$TARGET" hold extra 2>&1); rc=$?
if [ "$rc" -eq 2 ] && printf '%s' "$out" | grep -q 'Too many arguments'; then
    ok "extra arguments rejected with rc 2"
else
    bad "extra argument handling rc=$rc"
fi

# 3. default path when already up to date still runs plugin update/check and patch
new_case uptodate
fake_opencode "$BIN" 2.5.1 "$CALL_LOG"
STUB_LATEST=2.5.1
out=$(run_oc 2>&1); rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q 'Binary already up to date (2.5.1)' \
    && grep -q 'update/api/latest' "$CURL_LOG" \
    && ! grep -q 'registry.npmjs.org' "$CURL_LOG" \
    && grep -q '^plugin update$' "$CALL_LOG" && grep -q '^plugin check$' "$CALL_LOG" \
    && [ -s "$PATCH_LOG" ] && [ -z "$(ls "$WORK"/opencode-backup-* 2>/dev/null)" ]; then
    ok "default up-to-date path runs plugins and timeout patch"
else
    bad "default up-to-date path rc=$rc"
fi

# 4. standalone update: installs new binary, backs up old one, prunes older backup, clears cache
new_case update
fake_opencode "$BIN" 2.4.0 "$CALL_LOG"
cp "$BIN" "$CASE/old-copy"
STUB_LATEST=2.5.1
make_tgz 2.5.1 "$CASE/cli.tgz"
STUB_TGZ="$CASE/cli.tgz"
printf 'older\n' > "$WORK/opencode-backup-1.0.0"
out=$(run_oc 2>&1); rc=$?
new_ver=$("$BIN" --version 2>/dev/null | awk '{print $NF}')
if [ "$rc" -eq 0 ] && [ "$new_ver" = "v2.5.1" ] \
    && grep -q 'Install verified (2.5.1)' <<<"$out" \
    && [ -f "$WORK/opencode-backup-2.4.0" ] && cmp -s "$WORK/opencode-backup-2.4.0" "$CASE/old-copy" \
    && [ ! -e "$WORK/opencode-backup-1.0.0" ] && [ ! -e "$WORK/cache" ] \
    && grep -q '^plugin update$' "$CASE/pkg-calls.log" && grep -q '^plugin check$' "$CASE/pkg-calls.log" \
    && [ ! -e "$SUDO_LOG" ]; then
    ok "standalone update installs, backs up, prunes old backup, clears cache"
else
    bad "standalone update rc=$rc new=$new_ver"
    printf '%s\n' "$out"
fi

# 5. hold / unhold idempotency, held run skips metadata+binary but updates plugins, unhold resumes
new_case hold
fake_opencode "$BIN" 2.5.1 "$CALL_LOG"
out=$(run_oc hold 2>&1); rc1=$?
out2=$(run_oc hold 2>&1); rc2=$?
held_content=$(tr -d '[:space:]' < "$WORK/hold" 2>/dev/null || true)
if [ "$rc1" -eq 0 ] && [ "$rc2" -eq 0 ] && [ "$held_content" = "2.5.1" ] \
    && grep -q 'Already holding opencode 2.5.1' <<<"$out2"; then
    ok "hold records active version and is idempotent"
else
    bad "hold rc1=$rc1 rc2=$rc2 content=$held_content"
fi

STUB_LATEST=9.9.9
: > "$CALL_LOG"; : > "$CURL_LOG"; : > "$PATCH_LOG"
out=$(run_oc 2>&1); rc=$?
ver=$("$BIN" --version 2>/dev/null | awk '{print $NF}')
if [ "$rc" -eq 0 ] && [ "$ver" = "v2.5.1" ] && [ ! -s "$CURL_LOG" ] \
    && grep -q 'held at opencode 2.5.1' <<<"$out" \
    && grep -q '^plugin update$' "$CALL_LOG" && grep -q '^plugin check$' "$CALL_LOG" \
    && [ -s "$PATCH_LOG" ] && [ -z "$(ls "$WORK"/opencode-backup-* 2>/dev/null)" ]; then
    ok "held update skips curl and binary swap, still updates plugins"
else
    bad "held update rc=$rc ver=$ver"
    printf '%s\n' "$out"
fi

out=$(run_oc unhold 2>&1); rc1=$?
out2=$(run_oc unhold 2>&1); rc2=$?
if [ "$rc1" -eq 0 ] && [ "$rc2" -eq 0 ] && [ ! -e "$WORK/hold" ] \
    && grep -q 'Not held' <<<"$out2"; then
    ok "unhold removes hold and is idempotent"
else
    bad "unhold rc1=$rc1 rc2=$rc2"
fi

STUB_LATEST=9.9.9
make_tgz 9.9.9 "$CASE/cli-9.9.9.tgz"
STUB_TGZ="$CASE/cli-9.9.9.tgz"
: > "$CURL_LOG"; : > "$CALL_LOG"
out=$(run_oc 2>&1); rc=$?
ver=$("$BIN" --version 2>/dev/null | awk '{print $NF}')
if [ "$rc" -eq 0 ] && [ "$ver" = "v9.9.9" ] && grep -q 'update/api/latest' "$CURL_LOG" \
    && grep -q '^plugin update$' "$CASE/pkg-calls.log"; then
    ok "unhold resumes metadata check and binary update"
else
    bad "unhold resume rc=$rc ver=$ver"
    printf '%s\n' "$out"
fi

# 6. hold version mismatch warns, updates hold to active version, keeps active binary
new_case mismatch
fake_opencode "$BIN" 2.5.1 "$CALL_LOG"
printf '2.4.0\n' > "$WORK/hold"
STUB_LATEST=9.9.9
out=$(run_oc 2>&1); rc=$?
held_content=$(tr -d '[:space:]' < "$WORK/hold" 2>/dev/null || true)
ver=$("$BIN" --version 2>/dev/null | awk '{print $NF}')
if [ "$rc" -eq 0 ] && [ "$ver" = "v2.5.1" ] && [ ! -s "$CURL_LOG" ] \
    && [ "$held_content" = "2.5.1" ] \
    && grep -q 'Active opencode version 2.5.1 differs from held version 2.4.0' <<<"$out" \
    && grep -q '^plugin update$' "$CALL_LOG"; then
    ok "hold mismatch warns, updates hold to active, keeps binary"
else
    bad "hold mismatch rc=$rc ver=$ver hold=$held_content"
    printf '%s\n' "$out"
fi

# 7. hold refuses to record an unrecognized active version
new_case badhold
cat > "$BIN" <<EOF
#!/usr/bin/env bash
if [ "\${1:-}" = "--version" ]; then echo "garbage output"; exit 0; fi
printf '%s\n' "\${*:-}" >> "$CALL_LOG"
exit 0
EOF
chmod 755 "$BIN"
out=$(run_oc hold 2>&1); rc=$?
if [ "$rc" -eq 1 ] && [ ! -e "$WORK/hold" ] && grep -q 'Cannot determine the active opencode version' <<<"$out"; then
    ok "hold rejects an unrecognized active version"
else
    bad "bad hold rc=$rc"
    printf '%s\n' "$out"
fi

# 8. metadata failure returns nonzero but plugins are still processed
new_case metafail
fake_opencode "$BIN" 2.5.1 "$CALL_LOG"
STUB_CURL_FAIL=1
out=$(run_oc 2>&1); rc=$?
ver=$("$BIN" --version 2>/dev/null | awk '{print $NF}')
if [ "$rc" -eq 1 ] && [ "$ver" = "v2.5.1" ] \
    && grep -q 'Cannot fetch a valid latest version' <<<"$out" \
    && grep -q '^plugin update$' "$CALL_LOG" && grep -q '^plugin check$' "$CALL_LOG"; then
    ok "metadata failure returns rc 1 and still runs plugins"
else
    bad "metadata failure rc=$rc ver=$ver"
    printf '%s\n' "$out"
fi

# 9. backup failure aborts replacement and returns nonzero
new_case backupfail
fake_opencode "$BIN" 2.4.0 "$CALL_LOG"
STUB_LATEST=2.5.1
make_tgz 2.5.1 "$CASE/cli.tgz"
STUB_TGZ="$CASE/cli.tgz"
ORIG_CP=$(command -v cp)
cat > "$CASE/bin/cp" <<STUB
#!/usr/bin/env bash
for a in "\$@"; do
    case "\$a" in *opencode-backup-*) exit 1 ;; esac
done
exec "$ORIG_CP" "\$@"
STUB
chmod 755 "$CASE/bin/cp"
out=$(run_oc 2>&1); rc=$?
ver=$("$BIN" --version 2>/dev/null | awk '{print $NF}')
if [ "$rc" -eq 1 ] && [ "$ver" = "v2.4.0" ] \
    && grep -q 'Failed to back up' <<<"$out" \
    && ls "$WORK"/cache/cli-linux-*-2.5.1.tgz >/dev/null 2>&1; then
    ok "backup failure leaves binary intact, keeps cache, returns rc 1"
else
    bad "backup failure rc=$rc ver=$ver"
    printf '%s\n' "$out"
fi

# 10. plugin update failure returns nonzero; plugin check stays best effort
new_case pluginfail
cat > "$BIN" <<EOF
#!/usr/bin/env bash
if [ "\${1:-}" = "--version" ]; then printf 'opencode v2.5.1\n'; exit 0; fi
printf '%s\n' "\${*:-}" >> "$CALL_LOG"
if [ "\${1:-}" = "plugin" ] && [ "\${2:-}" = "update" ]; then exit 1; fi
exit 0
EOF
chmod 755 "$BIN"
STUB_LATEST=2.5.1
out=$(run_oc 2>&1); rc=$?
if [ "$rc" -eq 1 ] && grep -q 'opencode plugin update failed' <<<"$out" \
    && grep -q '^plugin check$' "$CALL_LOG"; then
    ok "plugin update failure returns rc 1, plugin check still runs"
else
    bad "plugin update failure rc=$rc"
    printf '%s\n' "$out"
fi

# 11. npm global layout: hold records active version and skips curl/npm while held
new_npm_case npmhold
out=$(run_oc hold 2>&1); rc=$?
held_content=$(tr -d '[:space:]' < "$WORK/hold" 2>/dev/null || true)
if [ "$rc" -eq 0 ] && [ "$held_content" = "2.5.1" ]; then
    ok "npm layout hold records active version"
else
    bad "npm layout hold rc=$rc content=$held_content"
fi

STUB_LATEST=9.9.9
: > "$CALL_LOG"; : > "$CURL_LOG"; : > "$NPM_LOG"; : > "$PATCH_LOG"
out=$(run_oc 2>&1); rc=$?
ver=$("$BIN" --version 2>/dev/null | awk '{print $NF}')
held_content=$(tr -d '[:space:]' < "$WORK/hold" 2>/dev/null || true)
if [ "$rc" -eq 0 ] && [ "$ver" = "v2.5.1" ] && [ "$held_content" = "2.5.1" ] \
    && [ ! -s "$CURL_LOG" ] && [ ! -s "$NPM_LOG" ] && [ ! -e "$SUDO_LOG" ] \
    && grep -q 'held at opencode 2.5.1' <<<"$out" \
    && grep -q '^plugin update$' "$CALL_LOG" && grep -q '^plugin check$' "$CALL_LOG" \
    && [ -s "$PATCH_LOG" ] && [ -z "$(ls "$WORK"/opencode-backup-* 2>/dev/null)" ]; then
    ok "npm layout held update skips curl/npm, keeps version and hold, still updates plugins"
else
    bad "npm layout held update rc=$rc ver=$ver hold=$held_content"
    printf '%s\n' "$out"
fi

# 12. npm global layout: unhold resumes update via npm with the correct prefix
out=$(run_oc unhold 2>&1); rc1=$?
if [ "$rc1" -eq 0 ] && [ ! -e "$WORK/hold" ]; then
    ok "npm layout unhold removes hold file"
else
    bad "npm layout unhold rc=$rc1"
fi

STUB_LATEST=9.9.9
: > "$CALL_LOG"; : > "$CURL_LOG"; : > "$NPM_LOG"
out=$(run_oc 2>&1); rc=$?
ver=$("$BIN" --version 2>/dev/null | awk '{print $NF}')
if [ "$rc" -eq 0 ] && [ "$ver" = "v9.9.9" ] \
    && grep -q 'update/api/latest' "$CURL_LOG" \
    && grep -qxF "i --omit=optional --no-save --prefix $NPM_PREFIX @opencode/cli@9.9.9" "$NPM_LOG" \
    && [ ! -e "$SUDO_LOG" ] && [ ! -d "$NPM_PREFIX/node_modules/node_modules" ] \
    && grep -q 'Binary updated -> 9.9.9' <<<"$out" \
    && grep -q '^plugin update$' "$CALL_LOG" && grep -q '^plugin check$' "$CALL_LOG"; then
    ok "npm layout update after unhold calls npm with correct prefix and verifies version"
else
    bad "npm layout update rc=$rc ver=$ver"
    printf '%s\n' "$out"
    printf '%s\n' "--- npm log ---"; cat "$NPM_LOG"
fi

# 13. npm global layout: non-writable prefix uses sudo stub and still updates/verifies
new_npm_case npmsudo
STUB_LATEST=9.9.9
STUB_SUDO_CHMOD_DIR="$NPM_PREFIX"
chmod 555 "$NPM_PREFIX"
out=$(run_oc 2>&1); rc=$?
ver=$("$BIN" --version 2>/dev/null | awk '{print $NF}')
if [ "$rc" -eq 0 ] && [ "$ver" = "v9.9.9" ] \
    && grep -qxF "npm i --omit=optional --no-save --prefix $NPM_PREFIX @opencode/cli@9.9.9" "$SUDO_LOG" \
    && grep -qxF "i --omit=optional --no-save --prefix $NPM_PREFIX @opencode/cli@9.9.9" "$NPM_LOG" \
    && grep -q '^plugin update$' "$CALL_LOG"; then
    ok "npm layout non-writable prefix uses sudo stub, correct prefix, verifies version"
else
    bad "npm layout sudo update rc=$rc ver=$ver"
    printf '%s\n' "$out"
    printf '%s\n' "--- sudo log ---"; cat "$SUDO_LOG"
fi
chmod 755 "$NPM_PREFIX" 2>/dev/null || true

# 14. PATH opencode resolves when ~/.opencode/bin/opencode does not exist (no OC_BIN override)
new_case pathnohome
mkdir -p "$CASE/pathbin"
fake_opencode "$CASE/pathbin/opencode" 2.5.1 "$CALL_LOG"
NO_OC_BIN=1
TEST_PATH_EXTRA="$CASE/pathbin"
out=$(run_oc hold 2>&1); rc=$?
held_content=$(tr -d '[:space:]' < "$WORK/hold" 2>/dev/null || true)
if [ "$rc" -eq 0 ] && [ "$held_content" = "2.5.1" ] \
    && grep -q 'Holding opencode 2.5.1' <<<"$out" \
    && ! grep -q 'Cannot determine' <<<"$out"; then
    ok "PATH opencode resolves when ~/.opencode/bin/opencode is absent and records hold"
else
    bad "PATH hold (absent ~/.opencode) rc=$rc content=$held_content"
    printf '%s\n' "$out"
fi

# 15. non-executable ~/.opencode binary and non-executable PATH entry are skipped
new_case pathnonexec
mkdir -p "$CASE/pathbin-first" "$CASE/pathbin-second" "$CASE_HOME/.opencode/bin"
fake_opencode "$CASE/pathbin-first/opencode" 9.9.9 "$CALL_LOG"
chmod 644 "$CASE/pathbin-first/opencode"
fake_opencode "$CASE/pathbin-second/opencode" 2.5.1 "$CALL_LOG"
cat > "$CASE_HOME/.opencode/bin/opencode" <<'EOF'
#!/usr/bin/env bash
printf 'opencode v9.9.9\n'
EOF
chmod 644 "$CASE_HOME/.opencode/bin/opencode"
NO_OC_BIN=1
TEST_PATH_EXTRA="$CASE/pathbin-first:$CASE/pathbin-second"
out=$(run_oc hold 2>&1); rc=$?
held_content=$(tr -d '[:space:]' < "$WORK/hold" 2>/dev/null || true)
if [ "$rc" -eq 0 ] && [ "$held_content" = "2.5.1" ] \
    && grep -q 'Holding opencode 2.5.1' <<<"$out" \
    && ! grep -q 'Cannot determine' <<<"$out"; then
    ok "non-executable ~/.opencode and PATH entries are skipped; hold records PATH version"
else
    bad "PATH hold (non-executable entries) rc=$rc content=$held_content"
    printf '%s\n' "$out"
fi

# 16. npm global layout resolves via PATH without OC_BIN; hold records version and is enforced
new_npm_case npmholdpath
NO_OC_BIN=1
out=$(run_oc hold 2>&1); rc=$?
held_content=$(tr -d '[:space:]' < "$WORK/hold" 2>/dev/null || true)
if [ "$rc" -eq 0 ] && [ "$held_content" = "2.5.1" ] \
    && grep -q 'Holding opencode 2.5.1' <<<"$out" \
    && ! grep -q 'Cannot determine' <<<"$out"; then
    ok "npm layout hold via PATH (no OC_BIN) records active version"
else
    bad "npm layout PATH hold rc=$rc content=$held_content"
    printf '%s\n' "$out"
fi
STUB_LATEST=9.9.9
: > "$CALL_LOG"; : > "$CURL_LOG"; : > "$NPM_LOG"; : > "$PATCH_LOG"
out=$(run_oc 2>&1); rc=$?
ver=$("$BIN" --version 2>/dev/null | awk '{print $NF}')
held_content=$(tr -d '[:space:]' < "$WORK/hold" 2>/dev/null || true)
if [ "$rc" -eq 0 ] && [ "$ver" = "v2.5.1" ] && [ "$held_content" = "2.5.1" ] \
    && [ ! -s "$CURL_LOG" ] && [ ! -s "$NPM_LOG" ] \
    && grep -q 'held at opencode 2.5.1' <<<"$out" \
    && grep -q '^plugin update$' "$CALL_LOG"; then
    ok "npm layout hold via PATH enforces hold without curl/npm and keeps version"
else
    bad "npm layout PATH held update rc=$rc ver=$ver hold=$held_content"
    printf '%s\n' "$out"
fi

# 17. no executable opencode anywhere: error is accurate, no fake active path, no hold written
new_case noactive
TEST_PATH_ONLY="$CASE/empty"
mkdir -p "$TEST_PATH_ONLY"
out=$(run_oc hold 2>&1); rc=$?
if [ "$rc" -eq 1 ] && [ ! -e "$WORK/hold" ] \
    && grep -q 'Cannot determine the active opencode version (no executable opencode found' <<<"$out"; then
    ok "missing opencode reports no executable found without pretending a path is active"
else
    bad "no-active error rc=$rc"
    printf '%s\n' "$out"
fi

exit "$fail"