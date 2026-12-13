#!/bin/sh
# Asks Claude Code itself for the usage: `claude -p "/usage"` prints a
# usage_report in its stream-json output. The widget never reads Claude
# Code's sign-in files and never calls the usage API with its token.
#
# Usage: usage_report.sh [poll|force|auth]
#   poll   reuse a report younger than CLAUDE_USAGE_TTL seconds (default 60)
#   force  always run /usage (the Refresh button)
#   auth   only print the AUTH line (polled while signed out)
#
# The account is Claude Code's own: CLAUDE_CONFIG_DIR if set, else ~/.claude.
# Several widgets on one account share one run per interval: the report is
# kept in $XDG_RUNTIME_DIR/claude-usage-widget/<cksum of the config dir>.*
# under a flock.
#
# Output, one item per line (parsed by contents/ui/usageparse.js):
#   NOCLI                       Claude Code not found; nothing else follows
#   AUTH <exit> <json>          `claude auth status --json` on one line
#   BUSY                        the lock was held too long; no data this time
#   UNSAFE <reason>             the run used turns or cost money: stop polling
#   HOOKS <n>                   hook events that ran anyway (managed hooks)
#   REPORT <json>               the stream-json assistant line (usage_report)
#   RESULT <json>               the stream-json result line
#   STATUS <exit> <cached 0|1> <age_s>
# Nothing follows AUTH when its exit status is not 0 (signed out).
#
# Test hooks: CLAUDE_USAGE_CLI (path of claude), CLAUDE_USAGE_TTL,
# CLAUDE_USAGE_TIMEOUT (seconds, default 60).

MODE=${1:-poll}
TTL=${CLAUDE_USAGE_TTL:-60}
TIMEOUT=${CLAUDE_USAGE_TIMEOUT:-60}
umask 077

# --- Claude Code ------------------------------------------------------------
# plasmashell's PATH often lacks ~/.local/bin, so look in the usual install
# places and finally ask a login shell, like the terminal buttons do.
find_claude() {
    if [ -n "$CLAUDE_USAGE_CLI" ]; then
        [ -x "$CLAUDE_USAGE_CLI" ] && printf '%s\n' "$CLAUDE_USAGE_CLI"
        return
    fi
    c=$(command -v claude 2>/dev/null)
    if [ -n "$c" ]; then printf '%s\n' "$c"; return; fi
    for c in "$HOME/.local/bin/claude" "$HOME/.claude/local/claude"; do
        if [ -x "$c" ]; then printf '%s\n' "$c"; return; fi
    done
    # A login profile may print other things too: keep the first executable
    bash -lc 'command -v claude' 2>/dev/null </dev/null | while IFS= read -r c; do
        if [ -x "$c" ]; then printf '%s\n' "$c"; break; fi
    done
}

CLAUDE=$(find_claude)
if [ -z "$CLAUDE" ]; then
    echo "NOCLI"
    exit 0
fi

# --- Sign-in ----------------------------------------------------------------
# auth status is local and fast (~0.05 s); exit 1 when signed out.
AUTH_JSON=$(timeout -k 2 15 "$CLAUDE" auth status --json </dev/null 2>/dev/null)
AUTH_RC=$?
printf 'AUTH %s %s\n' "$AUTH_RC" "$(printf '%s' "$AUTH_JSON" | tr -d '\r\n')"
[ "$AUTH_RC" -eq 0 ] || exit 0
[ "$MODE" = "auth" ] && exit 0

# --- Shared state -------------------------------------------------------------
if [ -n "$XDG_RUNTIME_DIR" ] && [ -d "$XDG_RUNTIME_DIR" ]; then
    RUNTIME=$XDG_RUNTIME_DIR
    STATE="$RUNTIME/claude-usage-widget"
else
    RUNTIME=/tmp
    STATE="/tmp/claude-usage-widget-$(id -u)"
fi
mkdir -p "$STATE" 2>/dev/null
chmod 700 "$STATE" 2>/dev/null

CONFIG_DIR=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
CONFIG_DIR=$(cd "$CONFIG_DIR" 2>/dev/null && pwd -P || printf '%s' "$CONFIG_DIR")
KEY=$(printf '%s' "$CONFIG_DIR" | cksum | cut -d ' ' -f 1)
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
    TMP=$(mktemp "$STATE/.report.XXXXXX") || { rm -f "$RAW"; exit 1; }
    trap 'rm -f "$RAW" "$TMP"' EXIT HUP INT TERM

    # Hooks off, no transcript, no MCP servers, user settings only, run from
    # the runtime dir so no project settings or CLAUDE.md apply. Telemetry
    # and error reporting off. NOT CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC:
    # with it (Claude Code 2.1.339) usage_report.rate_limits.limits is null
    # unless another run fetched the limits in the last few minutes, while
    # the run takes about as long without it.
    ( unset CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC
      cd "$RUNTIME" && DISABLE_AUTOUPDATER=1 ENABLE_CLAUDEAI_MCP_SERVERS=false \
        DISABLE_TELEMETRY=1 DISABLE_ERROR_REPORTING=1 DISABLE_BUG_COMMAND=1 \
        nice -n 10 timeout -k 5 "$TIMEOUT" "$CLAUDE" -p "/usage" \
            --output-format stream-json --verbose --no-session-persistence \
            --settings '{"disableAllHooks":true}' --setting-sources user \
            --strict-mcp-config --safe-mode --include-hook-events \
            </dev/null >"$RAW" 2>/dev/null )
    RC=$?

    # Only the assistant and result lines are kept; the init line lists
    # paths, tools and plugins the widget has no use for.
    {
        echo "EXIT $RC"
        HOOKS=$(grep -c '"subtype":"hook_' "$RAW" 2>/dev/null)
        [ "${HOOKS:-0}" -gt 0 ] && echo "HOOKS $HOOKS"
        grep -m 1 '"type":"assistant"' "$RAW" | sed 's/^/REPORT /'
        grep -m 1 '"type":"result"' "$RAW" | sed 's/^/RESULT /'
    } >"$TMP"
    mv -f "$TMP" "$CACHE"
    rm -f "$RAW"
    trap - EXIT HUP INT TERM
fi

RC=$(sed -n 's/^EXIT //p' "$CACHE" | head -n 1)

# Fail-safe: /usage is a local command that costs nothing and takes no
# turns. If that ever changes, stop rather than spend the user's usage.
RESULT=$(grep '^RESULT ' "$CACHE")
if [ -n "$RESULT" ]; then
    if ! printf '%s' "$RESULT" | grep -Eq '"num_turns":[[:space:]]*0[,}]' \
        || ! printf '%s' "$RESULT" | grep -Eq '"total_cost_usd":[[:space:]]*0(\.0+)?[,}]'; then
        REASON="the /usage run used turns or cost (claude $("$CLAUDE" --version 2>/dev/null | head -n 1))"
        printf '%s\n' "$REASON" >"$MARKER"
        echo "UNSAFE $REASON"
    else
        rm -f "$MARKER"
    fi
fi

grep -v '^EXIT ' "$CACHE"
echo "STATUS ${RC:-1} $CACHED $AGE"
