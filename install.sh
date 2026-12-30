#!/bin/sh
# agent-tools install.sh — symlink this repo bin/* into ~/.local/bin, and
# optionally install the skill directory, opencode plugins, shared rules layer and persistent ssh-agent.
#
#   ./install.sh               # install all tools (symlink; old files backed up first)
#   ./install.sh --dry-run     # print what would happen, change nothing
#   ./install.sh --check       # only check consistency, change nothing (exit 0 when consistent)
#   ./install.sh --agent       # also install systemd user unit ssh-agent.service
#   ./install.sh --timers      # also install and enable systemd user timer net-verify.timer
#   ./install.sh --rules       # only install the shared rules layer symlink into ~/.config/opencode/
#   (plugins/* are installed to ~/.config/opencode/plugins/* by a normal install)
#   ./install.sh --rules --check    # only check whether the shared rules symlink is consistent
#   ./install.sh --rules --dry-run  # only preview the shared rules install
#
# Environment variables:
#   AGENT_TOOLS_BIN    install directory (default ~/.local/bin; legacy SSHKIT_BIN honored)
#   AGENT_TOOLS_SKILL  skill directory (default ~/.config/opencode/skills/session-search)
#   AGENT_TOOLS_PLUGIN plugin directory (default ~/.config/opencode/plugins)
#
# Idempotent: symlinks from this repo are not processed again; old files/plain files are backed up to
#   <install dir>/.bak-agent-tools-<YYYYMMDD>/; the rules layer is backed up to
#   ~/.config/opencode/.bak-rules-<YYYYMMDD>/ (neither goes into the repo).
# If the backup directory or a same-named entry already exists, -2, -3, ... is used as a unique directory; never overwrites or deletes.
set -eu

SRC=$(cd "$(dirname "$0")" && pwd)
DEST=${AGENT_TOOLS_BIN:-${SSHKIT_BIN:-$HOME/.local/bin}}
SKILL_SRC=$SRC/skills/session-search
SKILL_DEST=${AGENT_TOOLS_SKILL:-$HOME/.config/opencode/skills/session-search}
PLUGIN_SRC=$SRC/plugins
PLUGIN_DEST=${AGENT_TOOLS_PLUGIN:-$HOME/.config/opencode/plugins}
STAMP=$(date +%Y%m%d)
BAK=$DEST/.bak-agent-tools-$STAMP
RULES_SRC=$SRC/rules/shared
RULES_DEST=$HOME/.config/opencode
RULES_BAK=$RULES_DEST/.bak-rules-$STAMP
PLUGIN_BAK=$PLUGIN_DEST/.bak-agent-tools-$STAMP
# Shared rules manifest (11 entries): a new shared file must go into both rules/shared/ and this list.
# The machine-local ~/AGENTS.md and ~/agents-docs/ are never listed here.
RULES_LIST="AGENTS.md agents-docs/android-module.md agents-docs/context-memory.md agents-docs/dsh.md agents-docs/general.md agents-docs/gh.md agents-docs/opencode.md agents-docs/security.md agents-docs/ssh-tools.md agents-docs/subagents.md agents-docs/web.md"

DRY=0
CHECK=0
AGENT=0
TIMERS=0
RULES=0
for a in "$@"; do
    case $a in
        --dry-run) DRY=1 ;;
        --check) CHECK=1 ;;
        --agent) AGENT=1 ;;
        --timers) TIMERS=1 ;;
        --rules) RULES=1 ;;
        -h|--help) sed -n '2,23p' "$0"; exit 0 ;;
        *) echo "unknown argument: $a (try --help)" >&2; exit 2 ;;
    esac
done

[ "$DRY" = 1 ] && [ "$CHECK" = 1 ] && { echo "--dry-run and --check cannot be combined" >&2; exit 2; }

DRIFT=0
CHANGED=0

say() { printf '%s\n' "$*"; }
drift() { DRIFT=1; }

# Choose a backup directory for one item to be backed up, so nothing is overwritten or collides:
#   - base directory does not exist -> use base as is
#   - base exists and holds no same-named entry -> reuse base
#   - otherwise (base is not a directory, or already holds a same-named entry, which may be a plain file, a directory or a dangling link)
#     -> try <base>-2, <base>-3, ... and use the first directory that does not exist
# A same-named entry only means something is already there; an existing directory is never deleted or overwritten.
bak_dir_for() {
    base=$1
    nm=$2
    if [ ! -e "$base" ] && [ ! -L "$base" ]; then
        printf '%s\n' "$base"
    elif [ -d "$base" ] && [ ! -e "$base/$nm" ] && [ ! -L "$base/$nm" ]; then
        printf '%s\n' "$base"
    else
        i=2
        while [ -e "$base-$i" ] || [ -L "$base-$i" ]; do
            i=$((i + 1))
        done
        printf '%s\n' "$base-$i"
    fi
}

# Back up one existing file/link that is not from this repo: $1 = target path, $2 = base backup dir
backup_one() {
    dst=$1
    base=$2
    nm=${dst##*/}
    bdir=$(bak_dir_for "$base" "$nm")
    if [ "$DRY" = 1 ]; then
        say "  backup: $dst -> $bdir/"
        return 0
    fi
    mkdir -p "$bdir"
    mv -f "$dst" "$bdir/"
    say "  backup: $dst -> $bdir/"
}

# Install one symlink: $1 = source, $2 = target, $3 = display name, $4 = optional backup dir
link_one() {
    src=$1; dst=$2; label=$3; bdir=${4:-$BAK}
    want=$(readlink "$dst" 2>/dev/null || true)
    if [ -L "$dst" ] && [ "$want" = "$src" ]; then
        say "  up to date: $label -> $src"
        return 0
    fi
    if [ "$CHECK" = 1 ]; then
        if [ -e "$dst" ] || [ -L "$dst" ]; then
            say "  mismatch: $label (current: ${want:-plain file}) should be -> $src"
        else
            say "  missing: $label should be -> $src"
        fi
        drift
        return 0
    fi
    if [ "$DRY" = 1 ]; then
        if [ -e "$dst" ] || [ -L "$dst" ]; then
            backup_one "$dst" "$bdir"
        fi
        say "  link: $label -> $src"
        return 0
    fi
    mkdir -p "$(dirname "$dst")"
    if [ -e "$dst" ] || [ -L "$dst" ]; then
        backup_one "$dst" "$bdir"
    fi
    ln -s "$src" "$dst"
    say "  link: $label -> $src"
    CHANGED=1
}

# Install the shared rules layer: the 10 files under $RULES_SRC -> matching paths under $RULES_DEST (symlink).
# Only the shared files in RULES_LIST are handled; the machine-local ~/AGENTS.md and ~/agents-docs/ are never listed here.
rules_install() {
    say "shared rules source: $RULES_SRC"
    say "install dir: $RULES_DEST"
    say ""
    for rel in $RULES_LIST; do
        if [ ! -f "$RULES_SRC/$rel" ]; then
            say "  source missing: $rel (repo rules/shared is incomplete)"
            drift
            continue
        fi
        link_one "$RULES_SRC/$rel" "$RULES_DEST/$rel" "$rel" "$RULES_BAK"
    done
    # An md file in the source that is not in the manifest is reported so the manifest is updated; counts as drift under --check.
    for f in "$RULES_SRC"/AGENTS.md "$RULES_SRC"/agents-docs/*.md; do
        [ -f "$f" ] || continue
        rel=${f#"$RULES_SRC"/}
        case " $RULES_LIST " in
            *" $rel "*) ;;
            *) say "  unlisted file: $rel (a new shared file must be added to both rules/shared/ and the install.sh manifest)"; drift ;;
        esac
    done
}

if [ "$RULES" = 1 ]; then
    rules_install
else
    say "install dir: $DEST"
    say "tools source: $SRC/bin"
    say ""

    for f in "$SRC"/bin/*; do
        [ -f "$f" ] || continue
        n=${f##*/}
        case $n in
            *.bak|*.bak-*|*~|__pycache__) continue ;;
        esac
        link_one "$f" "$DEST/$n" "$n"
    done

    if [ -d "$SKILL_SRC" ]; then
        say ""
        say "skill: $SKILL_DEST"
        link_one "$SKILL_SRC" "$SKILL_DEST" "session-search (skill)" \
            "$HOME/.config/opencode/skills/.bak-agent-tools-$STAMP"
    fi

    if [ -d "$PLUGIN_SRC" ]; then
        say ""
        say "plugins: $PLUGIN_DEST"
        for d in "$PLUGIN_SRC"/*; do
            [ -d "$d" ] || continue
            n=${d##*/}
            case $n in .bak-*|__pycache__|node_modules) continue ;; esac
            link_one "$d" "$PLUGIN_DEST/$n" "$n (plugin)" "$PLUGIN_BAK"
        done
    fi
fi

if [ "$CHECK" = 1 ]; then
    say ""
    if [ "$DRIFT" = 1 ]; then
        say "result: drift found (run ./install.sh to install; use --rules for the rules layer)"
        exit 1
    fi
    say "result: everything is consistent"
    exit 0
fi

if [ "$DRY" = 1 ]; then
    say ""
    say "(--dry-run: nothing above was changed)"
    exit 0
fi

# The rules-layer mode ends here: no tool PATH hint, no ssh-agent.
if [ "$RULES" = 1 ]; then
    exit 0
fi

case ":$PATH:" in
    *":$DEST:"*) ;;
    *) say "note: $DEST is not in PATH; add it to your shell config" ;;
esac

if [ "$AGENT" = 1 ]; then
    if ! command -v systemctl >/dev/null 2>&1; then
        say "skipping --agent: systemd not available" >&2
        exit 0
    fi
    mkdir -p "$HOME/.config/systemd/user"
    install -m 0644 "$SRC/systemd/ssh-agent.service" "$HOME/.config/systemd/user/ssh-agent.service"
    systemctl --user daemon-reload
    systemctl --user enable --now ssh-agent
    say "ssh-agent enabled: socket = $HOME/.ssh/agent.sock"
    say "If the private key has a passphrase, add to the shell config:"
    say "  export SSH_ASKPASS=\"\$HOME/.ssh/askpass.sh\""
    say "  export SSH_ASKPASS_REQUIRE=force"
    say "  ssh-unlock"
fi

if [ "$TIMERS" = 1 ]; then
    if ! command -v systemctl >/dev/null 2>&1; then
        say "skipping --timers: systemd not available" >&2
        exit 0
    fi
    mkdir -p "$HOME/.config/systemd/user"
    install -m 0644 "$SRC/systemd/net-verify.service" "$HOME/.config/systemd/user/net-verify.service"
    install -m 0644 "$SRC/systemd/net-verify.timer" "$HOME/.config/systemd/user/net-verify.timer"
    systemctl --user daemon-reload
    systemctl --user enable --now net-verify.timer
    say "net-verify.timer enabled (2 min after boot + once a day; failures go to journal -t net-verify)"
    say "  inspect: systemctl --user list-timers net-verify.timer"
    say "  logs: journalctl --user -t net-verify -n 20"
fi

cat <<'EOF'

Also recommended in ~/.ssh/config (connection reuse, a single ssh drops from 227ms to 15ms):

Host *
    IdentityAgent ~/.ssh/agent.sock
    AddKeysToAgent yes
    ControlMaster auto
    ControlPath ~/.ssh/cm/%C
    ControlPersist 30m
    ConnectTimeout 15
    StrictHostKeyChecking accept-new

Create the socket directory first: mkdir -p ~/.ssh/cm && chmod 700 ~/.ssh/cm
EOF