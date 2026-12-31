#!/usr/bin/env bash
# Test harness for sync-obsidian.
#
# Uses only temporary repositories under ${TMPDIR:-/tmp} and an isolated cache
# directory; it never touches the real vault or any real remote.
# SYNC_OBSIDIAN_TEST_DIR overrides the temporary working base directory.
#
# Usage:
#   sync-obsidian.sh [path/to/sync-obsidian]
#   SYNC_OBSIDIAN=/path/to/sync-obsidian sync-obsidian.sh

set -u

SYNC_BIN="${1:-${SYNC_OBSIDIAN:-sync-obsidian}}"
if ! command -v "$SYNC_BIN" >/dev/null 2>&1; then
    echo "sync-obsidian executable not found: $SYNC_BIN" >&2
    exit 2
fi
SYNC_BIN="$(command -v "$SYNC_BIN")"

WORK_BASE="${SYNC_OBSIDIAN_TEST_DIR:-${TMPDIR:-/tmp}}"
mkdir -p "$WORK_BASE"
ROOT="$(mktemp -d "$WORK_BASE/sync-obsidian-test.XXXXXX")"
trap 'rm -rf "$ROOT"' EXIT

export XDG_CACHE_HOME="$ROOT/cache"
export GIT_CONFIG_GLOBAL="$ROOT/empty.gitconfig"
export GIT_CONFIG_NOSYSTEM=1
: > "$GIT_CONFIG_GLOBAL"
unset OBSIDIAN_VAULT_DIR OBSIDIAN_SYNC_BRANCH OBSIDIAN_SYNC_REMOTE

TOTAL=0
CURRENT=""

pass() {
    TOTAL=$((TOTAL + 1))
    printf '  ok  %s\n' "$1"
}

fail() {
    printf 'FAIL [%s]: %s\n' "$CURRENT" "$1" >&2
    exit 1
}

assert_eq() {
    if [ "$2" = "$3" ]; then
        pass "$1"
    else
        fail "$1 (expected '$2', got '$3')"
    fi
}

assert_contains() {
    case "$3" in
        *"$2"*) pass "$1" ;;
        *)
            printf '%s\n' "$3" >&2
            fail "$1 (missing: $2)"
            ;;
    esac
}

assert_not_contains() {
    case "$3" in
        *"$2"*)
            printf '%s\n' "$3" >&2
            fail "$1 (unexpected: $2)"
            ;;
        *) pass "$1" ;;
    esac
}

assert_file_absent() {
    if [ -e "$2" ]; then
        fail "$1 (exists: $2)"
    else
        pass "$1"
    fi
}

json_field() {
    python3 -c '
import json, sys
data = json.load(sys.stdin)
for key in sys.argv[1].split("."):
    if key.isdigit():
        data = data[int(key)]
    else:
        data = data[key]
if isinstance(data, bool):
    print("true" if data else "false")
elif data is None:
    print("null")
else:
    print(data)
' "$1"
}

sync_cmd() {
    "$SYNC_BIN" --vault "$VAULT" "$@"
}

make_repo() {
    local name="$1"
    CASE_DIR="$ROOT/$name"
    mkdir -p "$CASE_DIR"
    VAULT="$CASE_DIR/vault"
    OTHER="$CASE_DIR/other"
    REMOTE="$CASE_DIR/remote.git"
    git init --bare -b main "$REMOTE" >/dev/null 2>&1
    git init -b main "$VAULT" >/dev/null 2>&1
    git -C "$VAULT" config user.name "Test User"
    git -C "$VAULT" config user.email "test@example.com"
    printf 'line1\nline2\nline3\n' > "$VAULT/shared.md"
    printf 'base\n' > "$VAULT/base.md"
    git -C "$VAULT" add -A
    git -C "$VAULT" commit -m "initial" >/dev/null 2>&1
    git -C "$VAULT" remote add origin "$REMOTE"
    git -C "$VAULT" push -u origin main >/dev/null 2>&1
    git clone -q "$REMOTE" "$OTHER" >/dev/null 2>&1
    git -C "$OTHER" config user.name "Other User"
    git -C "$OTHER" config user.email "other@example.com"
}

make_empty_repo() {
    local name="$1"
    CASE_DIR="$ROOT/$name"
    mkdir -p "$CASE_DIR"
    VAULT="$CASE_DIR/vault"
    REMOTE="$CASE_DIR/remote.git"
    git init --bare -b main "$REMOTE" >/dev/null 2>&1
    git init -b main "$VAULT" >/dev/null 2>&1
    git -C "$VAULT" config user.name "Test User"
    git -C "$VAULT" config user.email "test@example.com"
    printf 'first\n' > "$VAULT/base.md"
    git -C "$VAULT" add -A
    git -C "$VAULT" commit -m "initial" >/dev/null 2>&1
    git -C "$VAULT" remote add origin "$REMOTE"
}

other_push_change() {
    # other_push_change <file> <append-line> <commit-message>
    printf '%s\n' "$3" >> "$OTHER/$1"
    git -C "$OTHER" add -A
    git -C "$OTHER" commit -m "$2" >/dev/null 2>&1
    git -C "$OTHER" push >/dev/null 2>&1
}

echo "sync-obsidian tests: $SYNC_BIN"
echo "work directory: $ROOT"

CURRENT="status and no-op sync"
make_repo noop
out=$(sync_cmd --status 2>&1); rc=$?
assert_eq "status exits 0 on a healthy vault" 0 "$rc"
assert_contains "status reports clean worktree" "Work tree:     clean" "$out"
out=$(sync_cmd --status --json); rc=$?
assert_eq "status --json exits 0" 0 "$rc"
assert_eq "status --json reports clean" "true" "$(printf '%s' "$out" | json_field ok)"
head_before=$(git -C "$VAULT" rev-parse HEAD)
out=$(sync_cmd 2>&1); rc=$?
assert_eq "no-op sync exits 0" 0 "$rc"
assert_contains "no-op sync says nothing to commit" "No working tree changes to commit." "$out"
assert_eq "no-op sync leaves HEAD unchanged" "$head_before" "$(git -C "$VAULT" rev-parse HEAD)"

CURRENT="commit, rebase-state pull, and push"
make_repo basic
echo "change" >> "$VAULT/base.md"
out=$(sync_cmd -m "test: update base" 2>&1); rc=$?
assert_eq "sync with changes exits 0" 0 "$rc"
assert_contains "sync reports created commit" "Created commit" "$out"
assert_contains "sync reports push" "Pushed 1 commit(s) to origin/main." "$out"
head_sha=$(git -C "$VAULT" rev-parse HEAD)
remote_sha=$(git -C "$REMOTE" rev-parse refs/heads/main)
assert_eq "remote main matches local HEAD" "$head_sha" "$remote_sha"
assert_eq "commit message preserved" "test: update base" "$(git -C "$VAULT" log -1 --format=%s)"
assert_eq "worktree is clean after sync" "" "$(git -C "$VAULT" status --porcelain=v1)"

CURRENT="default commit message format"
make_repo defaultmsg
echo "change" >> "$VAULT/base.md"
out=$(sync_cmd 2>&1); rc=$?
assert_eq "sync without -m exits 0" 0 "$rc"
subject=$(git -C "$VAULT" log -1 --format=%s)
case "$subject" in
    "📱 mobile sync: "*)
        pass "default commit message has mobile sync prefix"
        ;;
    *)
        fail "unexpected default commit message: $subject"
        ;;
esac

CURRENT="first push creates missing remote branch"
make_empty_repo firstpush
out=$(sync_cmd -m "first push" 2>&1); rc=$?
assert_eq "first push exits 0" 0 "$rc"
assert_contains "first push notes missing remote branch" "does not exist yet" "$out"
assert_contains "first push reports new branch" "Pushed new branch origin/main" "$out"
assert_eq "remote branch created at local HEAD" \
    "$(git -C "$VAULT" rev-parse HEAD)" \
    "$(git -C "$REMOTE" rev-parse refs/heads/main)"
assert_eq "upstream remote recorded" "origin" \
    "$(git -C "$VAULT" config --get branch.main.remote)"
assert_eq "upstream merge ref recorded" "refs/heads/main" \
    "$(git -C "$VAULT" config --get branch.main.merge)"

CURRENT="existing unpushed commit is pushed"
make_repo unpushed
echo "local commit" >> "$VAULT/base.md"
git -C "$VAULT" add -A
git -C "$VAULT" commit -m "pre-existing local commit" >/dev/null 2>&1
local_head=$(git -C "$VAULT" rev-parse HEAD)
out=$(sync_cmd 2>&1); rc=$?
assert_eq "sync with unpushed commit exits 0" 0 "$rc"
assert_not_contains "unpushed commit is not recommitted" "Created commit" "$out"
assert_contains "unpushed commit is pushed" "Pushed 1 commit(s)" "$out"
assert_eq "remote now has unpushed commit" "$local_head" \
    "$(git -C "$REMOTE" rev-parse refs/heads/main)"

CURRENT="remote ahead with local change (rebase)"
make_repo rebase_ok
other_push_change "base.md" "remote change" "remote change"
echo "local change" >> "$VAULT/local.md"
out=$(sync_cmd -m "local change" 2>&1); rc=$?
assert_eq "rebase sync exits 0" 0 "$rc"
assert_contains "rebase reports rebase" "Rebased 1 local commit(s) onto origin/main." "$out"
assert_contains "rebased remote has remote change" "remote change" \
    "$(git -C "$REMOTE" show refs/heads/main:base.md)"
assert_contains "rebased remote has local change" "local change" \
    "$(git -C "$REMOTE" show refs/heads/main:local.md)"
assert_eq "history stays linear (no merge commits)" "0" \
    "$(git -C "$REMOTE" rev-list --merges --count refs/heads/main)"
assert_eq "worktree clean after rebase" "" "$(git -C "$VAULT" status --porcelain=v1)"

CURRENT="remote ahead with local change (merge)"
make_repo merge_ok
other_push_change "base.md" "remote change" "remote change"
echo "local change" >> "$VAULT/local.md"
out=$(sync_cmd --strategy merge -m "local merge change" 2>&1); rc=$?
assert_eq "merge sync exits 0" 0 "$rc"
assert_contains "merge reports merge" "Merged origin/main into main." "$out"
assert_contains "merged remote has remote change" "remote change" \
    "$(git -C "$REMOTE" show refs/heads/main:base.md)"
assert_contains "merged remote has local change" "local change" \
    "$(git -C "$REMOTE" show refs/heads/main:local.md)"
assert_eq "merge created a merge commit" "1" \
    "$(git -C "$REMOTE" rev-list --merges --count refs/heads/main)"
assert_eq "worktree clean after merge" "" "$(git -C "$VAULT" status --porcelain=v1)"

CURRENT="rebase conflict is aborted cleanly"
make_repo conflict_rebase
sed -i 's/^line1$/remote line1/' "$OTHER/shared.md"
git -C "$OTHER" add -A
git -C "$OTHER" commit -m "remote conflicting change" >/dev/null 2>&1
git -C "$OTHER" push >/dev/null 2>&1
remote_before=$(git -C "$REMOTE" rev-parse refs/heads/main)
sed -i 's/^line1$/local line1/' "$VAULT/shared.md"
out=$(sync_cmd -m "local conflicting change" 2>&1); rc=$?
assert_eq "rebase conflict exits 3" 3 "$rc"
assert_contains "conflict names conflicting file" "shared.md" "$out"
assert_contains "conflict says rebase was aborted" "was aborted" "$out"
assert_contains "conflict gives pull --rebase hint" "pull --rebase" "$out"
assert_file_absent "no rebase-merge directory left" "$VAULT/.git/rebase-merge"
assert_file_absent "no rebase-apply directory left" "$VAULT/.git/rebase-apply"
assert_file_absent "no MERGE_HEAD left" "$VAULT/.git/MERGE_HEAD"
assert_eq "branch still main after abort" "main" \
    "$(git -C "$VAULT" symbolic-ref --short HEAD)"
assert_eq "local commit preserved after abort" "local conflicting change" \
    "$(git -C "$VAULT" log -1 --format=%s)"
assert_eq "remote unchanged after conflict" "$remote_before" \
    "$(git -C "$REMOTE" rev-parse refs/heads/main)"
assert_eq "no unmerged paths after abort" "" \
    "$(git -C "$VAULT" diff --name-only --diff-filter=U)"
assert_eq "worktree clean after aborted rebase" "" \
    "$(git -C "$VAULT" status --porcelain=v1)"

CURRENT="merge conflict is aborted cleanly (JSON)"
make_repo conflict_merge
sed -i 's/^line1$/remote line1/' "$OTHER/shared.md"
git -C "$OTHER" add -A
git -C "$OTHER" commit -m "remote conflicting change" >/dev/null 2>&1
git -C "$OTHER" push >/dev/null 2>&1
remote_before=$(git -C "$REMOTE" rev-parse refs/heads/main)
sed -i 's/^line1$/local line1/' "$VAULT/shared.md"
out=$(sync_cmd --strategy merge --json 2>&1); rc=$?
assert_eq "merge conflict exits 3" 3 "$rc"
assert_eq "JSON conflict ok=false" "false" "$(printf '%s' "$out" | json_field ok)"
assert_eq "JSON conflict kind=conflict" "conflict" \
    "$(printf '%s' "$out" | json_field error.kind)"
assert_contains "JSON conflict lists shared.md" "shared.md" \
    "$(printf '%s' "$out" | json_field error.files)"
assert_file_absent "no MERGE_HEAD left after merge abort" "$VAULT/.git/MERGE_HEAD"
assert_file_absent "no rebase-merge directory left" "$VAULT/.git/rebase-merge"
assert_eq "remote unchanged after merge conflict" "$remote_before" \
    "$(git -C "$REMOTE" rev-parse refs/heads/main)"
assert_eq "worktree clean after aborted merge" "" \
    "$(git -C "$VAULT" status --porcelain=v1)"

CURRENT="--no-push"
make_repo nopush
echo "change" >> "$VAULT/base.md"
remote_before=$(git -C "$REMOTE" rev-parse refs/heads/main)
out=$(sync_cmd --no-push -m "no push commit" 2>&1); rc=$?
assert_eq "--no-push exits 0" 0 "$rc"
assert_contains "--no-push reports skipped push" "Push skipped (--no-push)" "$out"
assert_eq "--no-push keeps remote unchanged" "$remote_before" \
    "$(git -C "$REMOTE" rev-parse refs/heads/main)"
assert_eq "--no-push commits locally" "no push commit" \
    "$(git -C "$VAULT" log -1 --format=%s)"
out=$(sync_cmd --status 2>&1); rc=$?
assert_eq "status after --no-push exits 0" 0 "$rc"
assert_contains "status shows ahead 1" "ahead 1, behind 0" "$out"
out=$(sync_cmd 2>&1); rc=$?
assert_eq "follow-up sync exits 0" 0 "$rc"
assert_contains "follow-up sync pushes pending commit" "Pushed 1 commit(s)" "$out"
assert_eq "remote updated by follow-up sync" \
    "$(git -C "$VAULT" rev-parse HEAD)" \
    "$(git -C "$REMOTE" rev-parse refs/heads/main)"

CURRENT="dry-run writes nothing"
make_repo dryrun
echo "dirty change" >> "$VAULT/base.md"
head_before=$(git -C "$VAULT" rev-parse HEAD)
status_before=$(git -C "$VAULT" status --porcelain=v1)
content_before=$(sha256sum "$VAULT/base.md")
remote_before=$(git -C "$REMOTE" rev-parse refs/heads/main)
out=$(sync_cmd --dry-run 2>&1); rc=$?
assert_eq "dry-run exits 0" 0 "$rc"
assert_contains "dry-run lists commit action" "stage and commit 1 change(s)" "$out"
assert_contains "dry-run lists push action" "push 1 commit(s)" "$out"
assert_contains "dry-run says no changes were made" "Dry run: no changes were made." "$out"
assert_eq "dry-run leaves HEAD unchanged" "$head_before" "$(git -C "$VAULT" rev-parse HEAD)"
assert_eq "dry-run leaves worktree unchanged" "$status_before" \
    "$(git -C "$VAULT" status --porcelain=v1)"
assert_eq "dry-run leaves file content unchanged" "$content_before" \
    "$(sha256sum "$VAULT/base.md")"
assert_eq "dry-run leaves index unstaged" "0" \
    "$(git -C "$VAULT" diff --cached --quiet; echo $?)"
assert_eq "dry-run leaves remote unchanged" "$remote_before" \
    "$(git -C "$REMOTE" rev-parse refs/heads/main)"
out=$(sync_cmd --dry-run --json 2>&1); rc=$?
assert_eq "dry-run --json exits 0" 0 "$rc"
assert_eq "dry-run JSON ok=true" "true" "$(printf '%s' "$out" | json_field ok)"
assert_eq "dry-run JSON would_commit=true" "true" \
    "$(printf '%s' "$out" | json_field plan.would_commit)"
assert_eq "dry-run JSON would_push=true" "true" \
    "$(printf '%s' "$out" | json_field plan.would_push)"
assert_contains "dry-run JSON lists changed file" "base.md" \
    "$(printf '%s' "$out" | json_field worktree.changes)"

CURRENT="dry-run with remote ahead (clean local)"
make_repo dryrun_remote
other_push_change "base.md" "remote change" "remote change"
out=$(sync_cmd --dry-run --json 2>&1); rc=$?
assert_eq "dry-run with remote ahead exits 0" 0 "$rc"
assert_eq "dry-run JSON would_commit=false" "false" \
    "$(printf '%s' "$out" | json_field plan.would_commit)"
assert_eq "dry-run JSON would_integrate=true" "true" \
    "$(printf '%s' "$out" | json_field plan.would_integrate)"
assert_eq "dry-run JSON would_push=null when uncertain" "null" \
    "$(printf '%s' "$out" | json_field plan.would_push)"
assert_eq "dry-run leaves remote unchanged" \
    "$(git -C "$REMOTE" rev-parse refs/heads/main)" \
    "$(git -C "$OTHER" rev-parse HEAD)"

CURRENT="repository preflight errors"
make_repo repo_errors
git -C "$VAULT" checkout --detach HEAD >/dev/null 2>&1
out=$(sync_cmd --status 2>&1); rc=$?
assert_eq "status with detached HEAD exits 6" 6 "$rc"
assert_contains "status reports detached HEAD" "detached" "$out"
out=$(sync_cmd 2>&1); rc=$?
assert_eq "sync with detached HEAD exits 6" 6 "$rc"
assert_contains "sync explains detached HEAD" "HEAD is detached" "$out"
git -C "$VAULT" checkout main >/dev/null 2>&1
git -C "$VAULT" checkout -b side >/dev/null 2>&1
out=$(sync_cmd --status 2>&1); rc=$?
assert_eq "status on wrong branch exits 6" 6 "$rc"
assert_contains "status reports branch mismatch" "Current branch is 'side'" "$out"
out=$(sync_cmd --json 2>&1); rc=$?
assert_eq "sync on wrong branch exits 6" 6 "$rc"
assert_eq "wrong-branch JSON error kind" "wrong_branch" \
    "$(printf '%s' "$out" | json_field error.kind)"
git -C "$VAULT" checkout main >/dev/null 2>&1
mkdir -p "$VAULT/.git/rebase-merge"
out=$(sync_cmd --status 2>&1); rc=$?
assert_eq "status with unfinished op exits 6" 6 "$rc"
assert_contains "status reports unfinished operation" "Unfinished Git operation" "$out"
out=$(sync_cmd 2>&1); rc=$?
assert_eq "sync with unfinished op exits 6" 6 "$rc"
rmdir "$VAULT/.git/rebase-merge"
mkdir -p "$ROOT/not_a_repo"
out=$("$SYNC_BIN" --vault "$ROOT/not_a_repo" --status 2>&1); rc=$?
assert_eq "status on non-repo exits 6" 6 "$rc"
assert_contains "status explains non-repo" "Not a Git repository" "$out"
out=$("$SYNC_BIN" --vault "$ROOT/does-not-exist" --status 2>&1); rc=$?
assert_eq "status on missing vault exits 6" 6 "$rc"
assert_contains "status explains missing vault" "does not exist" "$out"
make_repo no_remote_case
git -C "$VAULT" remote remove origin
out=$(sync_cmd --status 2>&1); rc=$?
assert_eq "status without remote exits 6" 6 "$rc"
assert_contains "status explains missing remote" "Remote 'origin' is not configured" "$out"
out=$(sync_cmd 2>&1); rc=$?
assert_eq "sync without remote exits 6" 6 "$rc"

CURRENT="concurrent lock"
make_repo lock_case
hook="$VAULT/.git/hooks/pre-commit"
cat > "$hook" <<'HOOK'
#!/bin/sh
sleep 2.5
exit 0
HOOK
chmod +x "$hook"
echo "slow change" >> "$VAULT/base.md"
"$SYNC_BIN" --vault "$VAULT" -m "slow commit" > "$CASE_DIR/sync1.out" 2>&1 &
first_pid=$!
saw_lock=0
for _ in $(seq 1 50); do
    status_out=$(sync_cmd --status 2>&1)
    case "$status_out" in
        *"held by another process"*)
            saw_lock=1
            break
            ;;
    esac
    sleep 0.1
done
assert_eq "status observes held lock" "1" "$saw_lock"
out=$(sync_cmd -m "concurrent attempt" 2>&1); rc=$?
assert_eq "concurrent sync exits 4" 4 "$rc"
assert_contains "concurrent sync names lock" "Another sync is already running" "$out"
rc1=0
wait "$first_pid" || rc1=$?
assert_eq "first sync still completes" 0 "$rc1"
assert_contains "first sync committed" "Created commit" "$(cat "$CASE_DIR/sync1.out")"
assert_contains "first sync pushed" "Pushed 1 commit(s)" "$(cat "$CASE_DIR/sync1.out")"
out=$(sync_cmd --status 2>&1)
assert_contains "lock is free after sync" "Lock:          free" "$out"

CURRENT="remote advances during push (single retry)"
make_repo race_case
echo "local race change" > "$VAULT/local.md"
cat > "$VAULT/.git/hooks/pre-push" <<HOOK
#!/bin/sh
if [ ! -f "$CASE_DIR/race.done" ]; then
    touch "$CASE_DIR/race.done"
    printf 'remote race change\n' >> "$OTHER/remote.md"
    git -C "$OTHER" add -A
    git -C "$OTHER" commit -m "race remote change" >/dev/null 2>&1
    git -C "$OTHER" push >/dev/null 2>&1
fi
exit 0
HOOK
chmod +x "$VAULT/.git/hooks/pre-push"
out=$(sync_cmd -m "local race change" 2>&1); rc=$?
assert_eq "race sync succeeds after retry" 0 "$rc"
assert_contains "race sync reports retry" "re-fetching and retrying once" "$out"
assert_contains "race sync reports rebase on retry" "Rebased 1 local commit(s)" "$out"
assert_contains "race remote has remote change" "remote race change" \
    "$(git -C "$REMOTE" show refs/heads/main:remote.md)"
assert_contains "race remote has local change" "local race change" \
    "$(git -C "$REMOTE" show refs/heads/main:local.md)"
assert_eq "race worktree clean" "" "$(git -C "$VAULT" status --porcelain=v1)"

CURRENT="--remote-url override leaves repo config untouched"
make_repo override_case
REMOTE2="$CASE_DIR/remote2.git"
git init --bare -b main "$REMOTE2" >/dev/null 2>&1
git -C "$VAULT" push "$REMOTE2" HEAD:refs/heads/main >/dev/null 2>&1
remote_orig_before=$(git -C "$REMOTE" rev-parse refs/heads/main)
config_before=$(sha256sum "$VAULT/.git/config")
echo "override change" >> "$VAULT/base.md"
out=$(sync_cmd --remote-url "$REMOTE2" -m "via override" 2>&1); rc=$?
assert_eq "override sync exits 0" 0 "$rc"
assert_eq "override pushed to override remote" \
    "$(git -C "$VAULT" rev-parse HEAD)" \
    "$(git -C "$REMOTE2" rev-parse refs/heads/main)"
assert_eq "override left original remote unchanged" "$remote_orig_before" \
    "$(git -C "$REMOTE" rev-parse refs/heads/main)"
assert_eq "override left .git/config byte-identical" "$config_before" \
    "$(sha256sum "$VAULT/.git/config")"

CURRENT="network and authentication errors"
make_repo net_case
cat > "$CASE_DIR/http401.py" <<'PY'
import http.server
import socketserver

class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(401)
        self.send_header("WWW-Authenticate", 'Basic realm="test"')
        self.end_headers()

    def log_message(self, *args):
        pass

with socketserver.TCPServer(("127.0.0.1", 0), Handler) as server:
    print(server.server_address[1], flush=True)
    server.serve_forever()
PY
python3 "$CASE_DIR/http401.py" > "$CASE_DIR/http_port" 2>/dev/null &
http_pid=$!
port=""
for _ in $(seq 1 50); do
    port=$(head -1 "$CASE_DIR/http_port" 2>/dev/null)
    [ -n "$port" ] && break
    sleep 0.1
done
if [ -z "$port" ]; then
    kill "$http_pid" 2>/dev/null
    fail "local 401 server did not start"
fi
out=$("$SYNC_BIN" --vault "$VAULT" --dry-run --json \
    --remote-url "http://127.0.0.1:$port/repo.git" 2>&1); rc=$?
kill "$http_pid" 2>/dev/null
wait "$http_pid" 2>/dev/null
assert_eq "missing credentials exits 5" 5 "$rc"
assert_eq "missing credentials classified as auth" "auth" \
    "$(printf '%s' "$out" | json_field error.kind)"
out=$(env -u no_proxy -u NO_PROXY -u http_proxy -u HTTP_PROXY -u all_proxy -u ALL_PROXY \
    https_proxy=http://127.0.0.1:9 http_proxy=http://127.0.0.1:9 \
    "$SYNC_BIN" --vault "$VAULT" --dry-run --json \
    --remote-url https://github.com/example-owner/example-vault.git 2>&1); rc=$?
assert_eq "proxy failure exits 5" 5 "$rc"
assert_eq "proxy failure classified as network" "network" \
    "$(printf '%s' "$out" | json_field error.kind)"

CURRENT="usage errors"
VAULT="$ROOT/override_case/vault"
out=$(sync_cmd --branch 'bad..name' 2>&1); rc=$?
assert_eq "invalid branch exits 2" 2 "$rc"
out=$(sync_cmd -m '' 2>&1); rc=$?
assert_eq "empty message exits 2" 2 "$rc"
out=$(sync_cmd --dry-run --status 2>&1); rc=$?
assert_eq "conflicting modes exit 2" 2 "$rc"

echo
echo "All $TOTAL assertions passed."