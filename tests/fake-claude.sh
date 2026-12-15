#!/bin/sh
# Stand-in for the claude CLI, for tests/runner_test.sh.
#
#   FAKE_MODE   ok (default) | signedout | unsafe | slow | noreport | hooks |
#               nocost (result without num_turns/total_cost_usd) |
#               badflag (an older claude rejecting a flag) |
#               twoassist (an assistant line before the one with usage_report)
#   FAKE_LOG    file that gets one line per /usage run
#   FAKE_SLEEP  seconds a "slow" run takes (default 2)
#   FAKE_EMAIL  e-mail auth status reports (default user@example.invalid)
#
# Every call without the safe environment and folder exits 97; a /usage run
# without its safety flags exits 99, so a test notices when one goes missing.

MODE=${FAKE_MODE:-ok}

safe_env() {
    [ "$DISABLE_AUTOUPDATER" = "1" ] && [ "$DISABLE_TELEMETRY" = "1" ] \
        && [ "$DISABLE_ERROR_REPORTING" = "1" ] && [ "$DISABLE_BUG_COMMAND" = "1" ] \
        && [ -z "$CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC" ] \
        && [ "$(pwd -P)" = "$(cd "${XDG_RUNTIME_DIR:-/tmp}" && pwd -P)" ]
}
safe_env || { echo "fake-claude: unsafe environment or folder" >&2; exit 97; }

if [ "$1" = "--version" ]; then
    echo "9.9.9 (Claude Code)"
    exit 0
fi

if [ "$1" = "auth" ] && [ "$2" = "status" ]; then
    if [ "$MODE" = "signedout" ]; then
        echo '{"loggedIn":false,"authMethod":"none","apiProvider":"firstParty","loginExpiresAt":null}'
        exit 1
    fi
    printf '{\n  "loggedIn": true,\n  "authMethod": "claude.ai",\n  "email": "%s",\n  "orgId": "org-1",\n  "subscriptionType": "max",\n  "planTier": "max_20x"\n}\n' \
        "${FAKE_EMAIL:-user@example.invalid}"
    exit 0
fi

if [ "$1" != "-p" ] || [ "$2" != "/usage" ]; then
    echo "fake-claude: unexpected arguments: $*" >&2
    exit 98
fi

if [ "$MODE" = "badflag" ]; then
    [ -n "$FAKE_LOG" ] && echo "run ${CLAUDE_CONFIG_DIR:-default}" >>"$FAKE_LOG"
    echo "error: unknown option '--safe-mode' sk-ant-oat01-SECRET" >&2
    exit 1
fi

ARGS=" $* "
for need in " --output-format stream-json " " --no-session-persistence " \
            ' --settings {"disableAllHooks":true} ' " --setting-sources user " \
            " --strict-mcp-config " " --safe-mode " " --include-hook-events "; do
    case "$ARGS" in
        *"$need"*) ;;
        *) echo "fake-claude: missing$need" >&2; exit 99 ;;
    esac
done
[ "$ENABLE_CLAUDEAI_MCP_SERVERS" = "false" ] || exit 99

[ -n "$FAKE_LOG" ] && echo "run ${CLAUDE_CONFIG_DIR:-default}" >>"$FAKE_LOG"

case "$MODE" in
    slow) sleep "${FAKE_SLEEP:-2}" ;;
esac

TURNS=0
COST=0
[ "$MODE" = "unsafe" ] && TURNS=1 && COST=0.0123

echo '{"type":"system","subtype":"init","cwd":"/run/user/1000","tools":["Bash"],"model":"x"}'
[ "$MODE" = "hooks" ] && echo '{"type":"system","subtype":"hook_started","hook_name":"SessionStart"}'
[ "$MODE" = "twoassist" ] && echo '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"first"}]}}'
if [ "$MODE" = "noreport" ]; then
    echo '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Total cost: $0.00"}]},"local_command_source":"<local-command-stdout>Total cost: $0.00</local-command-stdout>"}'
else
    echo '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"..."}]},"usage_report":{"session":{"total_cost_usd":0},"rate_limits":{"limits":[{"kind":"weekly_all","group":"weekly","percent":79,"severity":"warning","is_active":true,"resets_at":"2026-12-15T16:00:00.011529+00:00","scope":null}],"extra_usage":{"is_enabled":false,"monthly_limit":null,"used_credits":null,"utilization":null,"currency":null}}}}'
fi
if [ "$MODE" = "nocost" ]; then
    echo '{"is_error":true,"type":"result","subtype":"error_during_execution","result":"something failed"}'
else
    echo "{\"is_error\":false,\"num_turns\":$TURNS,\"type\":\"result\",\"subtype\":\"success\",\"total_cost_usd\":$COST,\"result\":\"Current week (all models): 79% used\"}"
fi
exit 0
