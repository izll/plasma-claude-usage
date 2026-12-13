#!/bin/sh
# Asks Claude Code itself for the usage: `claude -p "/usage"` prints a
# usage_report in its stream-json output. The widget never reads Claude
# Code's sign-in files and never calls the usage API with its token.
#
# Usage: usage_report.sh [poll|force|auth|which]
#   poll   reuse a report younger than CLAUDE_USAGE_TTL seconds (default 60)
#   force  always run /usage (the Refresh button)
#   auth   only print the AUTH line (polled while signed out)
#   which  only print CLI <path> or NOCLI (the widget's CLI check)
#
# The account is Claude Code's own: CLAUDE_CONFIG_DIR if set, else ~/.claude.
# Several widgets on one account share one run per interval: the report is
# kept in $XDG_RUNTIME_DIR/claude-usage-widget/<hash of config dir and
# account>.* under a flock. The account part (org id and e-mail from auth
# status) only ever goes into the hash.
#
# Output, one item per line (parsed by contents/ui/usageparse.js):
#   NOCLI                       Claude Code not found; nothing else follows
#   CLI <path>                  which mode: where Claude Code was found
#   AUTH <exit> <json>          `claude auth status --json` on one line
#   ERROR <reason>              no private state folder; no data this time
#   BUSY                        the lock was held too long; no data this time
#   UNSAFE <reason>             the run used turns or cost money: stop polling
#   HOOKS <n>                   hook events that ran anyway (managed hooks)
#   REPORT <json>               the stream-json assistant line with usage_report
#   RESULT <json>               the stream-json result line
#   STDERR <text>               claude's error output (start of it, one line)
#                               when the run printed no assistant line
#   STATUS <exit> <cached 0|1> <age_s>
# Nothing follows AUTH when its exit status is not 0 (signed out).
#
# Every claude process (lookup, auth status, --version, /usage) runs from
# the runtime folder with the auto-updater, telemetry, error reporting and
# the bug command off, under a timeout. Worst case for one invocation:
# lookup 10 + auth 12 + lock wait 70 + run 65 + version 12, about 170 s.
#
# Test hooks: CLAUDE_USAGE_CLI (path of claude), CLAUDE_USAGE_TTL,
# CLAUDE_USAGE_TIMEOUT (seconds, default 60), CLAUDE_USAGE_HOME_LOOKUP=0
# (skip the ~/.local/bin, ~/.claude/local and login-shell lookup).

MODE=${1:-poll}
TTL=${CLAUDE_USAGE_TTL:-60}
TIMEOUT=${CLAUDE_USAGE_TIMEOUT:-60}
umask 077

if [ -n "$XDG_RUNTIME_DIR" ] && [ -d "$XDG_RUNTIME_DIR" ]; then
    RUNTIME=$XDG_RUNTIME_DIR
    STATE="$RUNTIME/claude-usage-widget"
else
    RUNTIME=/tmp
    STATE="/tmp/claude-usage-widget-$(id -u)"
fi

# The same safe environment and folder for every claude process: no project
# settings or CLAUDE.md apply in the runtime folder. NOT
# CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC: with it (Claude Code 2.1.339)
# usage_report.rate_limits.limits is null unless another run fetched the
# limits in the last few minutes, and the run takes about as long without it.
safe() {
    ( unset CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC
      cd "$RUNTIME" || exit 1
      exec env DISABLE_AUTOUPDATER=1 DISABLE_TELEMETRY=1 DISABLE_ERROR_REPORTING=1 DISABLE_BUG_COMMAND=1 "$@" )
}

# --- Claude Code ------------------------------------------------------------
# plasmashell's PATH often lacks ~/.local/bin, so look in the usual install
# places and finally ask a login shell, like the terminal buttons do. The
# widget's CLI check uses this same lookup (which mode).
find_claude() {
    if [ -n "$CLAUDE_USAGE_CLI" ]; then
        [ -x "$CLAUDE_USAGE_CLI" ] && printf '%s\n' "$CLAUDE_USAGE_CLI"
        return
    fi
    c=$(command -v claude 2>/dev/null)
    case "$c" in /*) [ -x "$c" ] && { printf '%s\n' "$c"; return; } ;; esac
    [ "$CLAUDE_USAGE_HOME_LOOKUP" = "0" ] && return
    for c in "$HOME/.local/bin/claude" "$HOME/.claude/local/claude"; do
        if [ -x "$c" ]; then printf '%s\n' "$c"; return; fi
    done
    # A login profile may print other things too: keep the first executable
    safe timeout -k 2 10 bash -lc 'command -v claude' 2>/dev/null </dev/null | while IFS= read -r c; do
        case "$c" in /*) if [ -x "$c" ]; then printf '%s\n' "$c"; break; fi ;; esac
    done
}

CLAUDE=$(find_claude)
if [ -z "$CLAUDE" ]; then
    echo "NOCLI"
    exit 0
fi
if [ "$MODE" = "which" ]; then
    echo "CLI $CLAUDE"
    exit 0
fi

# --- Sign-in ----------------------------------------------------------------
# auth status is local and fast (~0.05 s); exit 1 when signed out.
AUTH_JSON=$(safe timeout -k 2 10 "$CLAUDE" auth status --json </dev/null 2>/dev/null)
AUTH_RC=$?
AUTH_JSON=$(printf '%s' "$AUTH_JSON" | tr -d '\r\n')
printf 'AUTH %s %s\n' "$AUTH_RC" "$AUTH_JSON"
[ "$AUTH_RC" -eq 0 ] || exit 0
[ "$MODE" = "auth" ] && exit 0

# --- Shared state -------------------------------------------------------------
# Only a folder of our own, not a link, mode 700: /tmp is shared, and a
# folder someone else made there could hold links or other reports.
mkdir -m 700 "$STATE" 2>/dev/null
if [ -L "$STATE" ] || [ ! -d "$STATE" ] || [ ! -O "$STATE" ]; then
    echo "ERROR state folder $STATE is not a private folder of this user"
    exit 0
fi
chmod 700 "$STATE" 2>/dev/null
if [ "$(stat -c %a "$STATE" 2>/dev/null)" != "700" ]; then
    echo "ERROR state folder $STATE is not mode 700"
    exit 0
fi

hash_of() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum | cut -c 1-16
    else
        cksum | cut -d ' ' -f 1
    fi
}

json_str() { # key: first string value of "key" in $AUTH_JSON
    printf '%s' "$AUTH_JSON" | sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\\([^\"]*\\)\".*/\\1/p" | head -n 1
}

CONFIG_DIR=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
CONFIG_DIR=$(cd "$CONFIG_DIR" 2>/dev/null && pwd -P || printf '%s' "$CONFIG_DIR")
# Another account after a re-login in the same folder gets another report
ACCOUNT="$(json_str storedLoginOrganizationUuid)|$(json_str orgId)|$(json_str email)"
KEY=$(printf '%s\n%s\n' "$CONFIG_DIR" "$ACCOUNT" | hash_of)
CACHE="$STATE/$KEY.report"
MARKER="$STATE/$KEY.unsafe"

# A run that used turns or money must never repeat by itself: the marker
# stops every poll on this account until a forced run (Refresh) is clean.
if [ "$MODE" != "force" ] && [ -e "$MARKER" ]; then
    echo "UNSAFE $(head -c 200 "$MARKER" | tr -d '\r\n')"
    echo "STATUS 0 1 0"
    exit 0
fi

# One run at a time per account; others wait for its report.
exec 9>"$STATE/$KEY.lock"
if command -v flock >/dev/null 2>&1; then
    if ! flock -w $((TIMEOUT + 10)) 9; then
        echo "BUSY"
        exit 0
    fi
fi

age_of() {
    m=$(stat -c %Y "$1" 2>/dev/null) || return 1
    echo $(( $(date +%s) - m ))
}

CACHED=0
AGE=0
if [ "$MODE" != "force" ] && [ -s "$CACHE" ]; then
    AGE=$(age_of "$CACHE") || AGE=""
    if [ -n "$AGE" ] && [ "$AGE" -ge 0 ] && [ "$AGE" -lt "$TTL" ]; then
        CACHED=1
    fi
fi

if [ "$CACHED" -eq 0 ]; then
    AGE=0
    RAW=$(mktemp "$STATE/.raw.XXXXXX") || exit 1
    ERR=$(mktemp "$STATE/.err.XXXXXX") || { rm -f "$RAW"; exit 1; }
    TMP=$(mktemp "$STATE/.report.XXXXXX") || { rm -f "$RAW" "$ERR"; exit 1; }
    trap 'rm -f "$RAW" "$ERR" "$TMP"' EXIT
    # Stopped from outside: leave, never write a half report into the cache
    trap 'exit 143' HUP INT TERM

    # Hooks off, no transcript, no MCP servers, user settings only.
    safe env ENABLE_CLAUDEAI_MCP_SERVERS=false \
        nice -n 10 timeout -k 5 "$TIMEOUT" "$CLAUDE" -p "/usage" \
            --output-format stream-json --verbose --no-session-persistence \
            --settings '{"disableAllHooks":true}' --setting-sources user \
            --strict-mcp-config --safe-mode --include-hook-events \
            </dev/null >"$RAW" 2>"$ERR"
    RC=$?

    # A timeout or a kill is no report: print it, keep the cache as it was
    case "$RC" in
        124 | 137 | 143)
            echo "STATUS $RC 0 0"
            exit 0 ;;
    esac

    # Only the assistant and result lines are kept; the init line lists
    # paths, tools and plugins the widget has no use for. The assistant
    # line with the usage_report, else the first one.
    ASSISTANT=$(grep '"type":"assistant"' "$RAW" | grep -m 1 '"usage_report"')
    [ -n "$ASSISTANT" ] || ASSISTANT=$(grep -m 1 '"type":"assistant"' "$RAW")
    {
        echo "EXIT $RC"
        HOOKS=$(grep -c '"subtype":"hook_' "$RAW" 2>/dev/null)
        [ "${HOOKS:-0}" -gt 0 ] && echo "HOOKS $HOOKS"
        [ -n "$ASSISTANT" ] && printf 'REPORT %s\n' "$ASSISTANT"
        grep -m 1 '"type":"result"' "$RAW" | sed 's/^/RESULT /'
        # Why there is no answer, e.g. an older claude rejecting a flag.
        # One line, printable, no token-like strings.
        if [ -z "$ASSISTANT" ] && [ -s "$ERR" ]; then
            printf 'STDERR %s\n' "$(head -c 300 "$ERR" | tr '\r\n\t' '   ' | tr -cd '[:print:]' \
                | sed 's/sk-ant-[A-Za-z0-9_-]*/sk-ant-***/g')"
        fi
    } >"$TMP"
    mv -f "$TMP" "$CACHE"
fi

RC=$(sed -n 's/^EXIT //p' "$CACHE" | head -n 1)

# Fail-safe: /usage is a local command that costs nothing and takes no
# turns. If that ever changes, stop rather than spend the user's usage. A
# missing field is unknown, not unsafe (the widget shows "no data").
num_field() {
    printf '%s' "$RESULT" | sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\\([0-9][0-9.eE+-]*\\).*/\\1/p" | head -n 1
}
positive() { [ -n "$1" ] && awk -v v="$1" 'BEGIN { exit !(v + 0 > 0) }'; }

RESULT=$(grep '^RESULT ' "$CACHE")
if [ -n "$RESULT" ]; then
    TURNS=$(num_field num_turns)
    COST=$(num_field total_cost_usd)
    if positive "$TURNS" || positive "$COST"; then
        VERSION=$(safe timeout -k 2 10 "$CLAUDE" --version </dev/null 2>/dev/null | head -n 1)
        REASON="the /usage run used turns or cost (turns ${TURNS:-?}, cost ${COST:-?}, claude $VERSION)"
        printf '%s\n' "$REASON" >"$MARKER"
        echo "UNSAFE $REASON"
    else
        rm -f "$MARKER"
    fi
fi

grep -v '^EXIT ' "$CACHE"
echo "STATUS ${RC:-1} $CACHED $AGE"
