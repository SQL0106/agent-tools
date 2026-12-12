#!/bin/sh
# agent-tools install.sh — 把本仓 bin/* 以符号链接装进 ~/.local/bin，
# 并按需安装技能目录、opencode 插件、共享规则层与常驻 ssh-agent。
#
#   ./install.sh               # 装全部工具（symlink；同名旧文件先备份）
#   ./install.sh --dry-run     # 只打印将做什么，不改动
#   ./install.sh --check       # 只检查是否已一致，不改动（一致 exit 0）
#   ./install.sh --agent       # 额外装 systemd user unit ssh-agent.service
#   ./install.sh --timers      # 额外装并启用 systemd user timer net-verify.timer
#   ./install.sh --rules       # 只装共享规则层 symlink 到 ~/.config/opencode/
#   （插件 plugins/* 随普通安装装到 ~/.config/opencode/plugins/*）
#   ./install.sh --rules --check    # 只检查共享规则 symlink 是否一致
#   ./install.sh --rules --dry-run  # 只预览共享规则安装
#
# 环境变量：
#   AGENT_TOOLS_BIN    安装目录（默认 ~/.local/bin；旧名 SSHKIT_BIN 兼容）
#   AGENT_TOOLS_SKILL  技能目录（默认 ~/.config/opencode/skills/session-search）
#   AGENT_TOOLS_PLUGIN 插件目录（默认 ~/.config/opencode/plugins）
#
# 幂等：本仓 symlink 不重复处理；旧文件/普通文件备份到
#   <安装目录>/.bak-agent-tools-<YYYYMMDD>/；规则层备份到
#   ~/.config/opencode/.bak-rules-<YYYYMMDD>/（均不进仓库）。
# 备份目录/同名项已存在时自动改用 -2、-3…… 唯一目录，绝不覆盖或删除。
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
# 共享规则清单（11 个）：新增共享文件必须同时进 rules/shared/ 与本清单。
# 本机层 ~/AGENTS.md 与 ~/agents-docs/ 永不在此列。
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
        *) echo "未知参数: $a（试试 --help）" >&2; exit 2 ;;
    esac
done

[ "$DRY" = 1 ] && [ "$CHECK" = 1 ] && { echo "--dry-run 与 --check 不能同时用" >&2; exit 2; }

DRIFT=0
CHANGED=0

say() { printf '%s\n' "$*"; }
drift() { DRIFT=1; }

# 为一个待备份项选择备份目录，保证不覆盖、不冲突：
#   - 基准目录不存在 → 直接用基准
#   - 基准目录存在且其中没有同名项 → 复用基准
#   - 否则（基准不是目录，或基准里已有同名项，可能是普通文件/目录/断链）
#     → 依次尝试 <base>-2、<base>-3……，用第一个不存在的目录
# 同名项只表示里面已有东西；已有目录绝不删除、绝不覆盖。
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

# 备份一个已存在的非本仓文件/链接：$1 = 目标路径，$2 = 备份基准目录
backup_one() {
    dst=$1
    base=$2
    nm=${dst##*/}
    bdir=$(bak_dir_for "$base" "$nm")
    if [ "$DRY" = 1 ]; then
        say "  备份: $dst -> $bdir/"
        return 0
    fi
    mkdir -p "$bdir"
    mv -f "$dst" "$bdir/"
    say "  备份: $dst -> $bdir/"
}

# 安装一个 symlink：$1 = 源，$2 = 目标，$3 = 展示名，$4 = 可选备份目录
link_one() {
    src=$1; dst=$2; label=$3; bdir=${4:-$BAK}
    want=$(readlink "$dst" 2>/dev/null || true)
    if [ -L "$dst" ] && [ "$want" = "$src" ]; then
        say "  一致: $label -> $src"
        return 0
    fi
    if [ "$CHECK" = 1 ]; then
        if [ -e "$dst" ] || [ -L "$dst" ]; then
            say "  不一致: $label（当前: ${want:-普通文件}）应为 -> $src"
        else
            say "  未安装: $label 应为 -> $src"
        fi
        drift
        return 0
    fi
    if [ "$DRY" = 1 ]; then
        if [ -e "$dst" ] || [ -L "$dst" ]; then
            backup_one "$dst" "$bdir"
        fi
        say "  链接: $label -> $src"
        return 0
    fi
    mkdir -p "$(dirname "$dst")"
    if [ -e "$dst" ] || [ -L "$dst" ]; then
        backup_one "$dst" "$bdir"
    fi
    ln -s "$src" "$dst"
    say "  链接: $label -> $src"
    CHANGED=1
}

# 安装共享规则层：$RULES_SRC 下 10 个文件 -> $RULES_DEST 对应位置（symlink）。
# 只处理 RULES_LIST 内的共享文件；本机层 ~/AGENTS.md 与 ~/agents-docs/ 永不在此列。
rules_install() {
    say "共享规则源: $RULES_SRC"
    say "安装目录: $RULES_DEST"
    say ""
    for rel in $RULES_LIST; do
        if [ ! -f "$RULES_SRC/$rel" ]; then
            say "  源缺失: $rel（仓库 rules/shared 不完整）"
            drift
            continue
        fi
        link_one "$RULES_SRC/$rel" "$RULES_DEST/$rel" "$rel" "$RULES_BAK"
    done
    # 源里出现清单外的 md：提示补清单；--check 时算不一致。
    for f in "$RULES_SRC"/AGENTS.md "$RULES_SRC"/agents-docs/*.md; do
        [ -f "$f" ] || continue
        rel=${f#"$RULES_SRC"/}
        case " $RULES_LIST " in
            *" $rel "*) ;;
            *) say "  清单外文件: $rel（新增共享文件必须同时进 rules/shared/ 与 install.sh 清单）"; drift ;;
        esac
    done
}

if [ "$RULES" = 1 ]; then
    rules_install
else
    say "安装目录: $DEST"
    say "工具来源: $SRC/bin"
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
        say "技能: $SKILL_DEST"
        link_one "$SKILL_SRC" "$SKILL_DEST" "session-search (skill)" \
            "$HOME/.config/opencode/skills/.bak-agent-tools-$STAMP"
    fi

    if [ -d "$PLUGIN_SRC" ]; then
        say ""
        say "插件: $PLUGIN_DEST"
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
        say "结果: 有未一致项（跑 ./install.sh 安装；规则层用 --rules）"
        exit 1
    fi
    say "结果: 已全部一致"
    exit 0
fi

if [ "$DRY" = 1 ]; then
    say ""
    say "（--dry-run：以上未做任何改动）"
    exit 0
fi

# 规则层模式到此结束，不打印工具 PATH 提示 / 不做 ssh-agent。
if [ "$RULES" = 1 ]; then
    exit 0
fi

case ":$PATH:" in
    *":$DEST:"*) ;;
    *) say "提示: $DEST 不在 PATH 里，请把它加进 shell 配置" ;;
esac

if [ "$AGENT" = 1 ]; then
    if ! command -v systemctl >/dev/null 2>&1; then
        say "跳过 --agent：没有 systemd" >&2
        exit 0
    fi
    mkdir -p "$HOME/.config/systemd/user"
    install -m 0644 "$SRC/systemd/ssh-agent.service" "$HOME/.config/systemd/user/ssh-agent.service"
    systemctl --user daemon-reload
    systemctl --user enable --now ssh-agent
    say "已启用 ssh-agent: socket = $HOME/.ssh/agent.sock"
    say "若私钥有口令，shell 配置里需要："
    say "  export SSH_ASKPASS=\"\$HOME/.ssh/askpass.sh\""
    say "  export SSH_ASKPASS_REQUIRE=force"
    say "  ssh-unlock"
fi

if [ "$TIMERS" = 1 ]; then
    if ! command -v systemctl >/dev/null 2>&1; then
        say "跳过 --timers：没有 systemd" >&2
        exit 0
    fi
    mkdir -p "$HOME/.config/systemd/user"
    install -m 0644 "$SRC/systemd/net-verify.service" "$HOME/.config/systemd/user/net-verify.service"
    install -m 0644 "$SRC/systemd/net-verify.timer" "$HOME/.config/systemd/user/net-verify.timer"
    systemctl --user daemon-reload
    systemctl --user enable --now net-verify.timer
    say "已启用 net-verify.timer（开机后 2min + 每天一次；失败写 journal -t net-verify）"
    say "  查看: systemctl --user list-timers net-verify.timer"
    say "  日志: journalctl --user -t net-verify -n 20"
fi

cat <<'EOF'

建议同时在 ~/.ssh/config 里加（复用连接，单条 ssh 从 227ms 降到 15ms）：

Host *
    IdentityAgent ~/.ssh/agent.sock
    AddKeysToAgent yes
    ControlMaster auto
    ControlPath ~/.ssh/cm/%C
    ControlPersist 30m
    ConnectTimeout 15
    StrictHostKeyChecking accept-new

先建 socket 目录：mkdir -p ~/.ssh/cm && chmod 700 ~/.ssh/cm
EOF