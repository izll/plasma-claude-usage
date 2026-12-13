#!/bin/sh
# Tests contents/scripts/usage_report.sh against tests/fake-claude.sh.
# Run: sh tests/runner_test.sh   (exit status 0 when every check passes)

HERE=$(cd "$(dirname "$0")" && pwd -P)
SCRIPT="$HERE/../contents/scripts/usage_report.sh"
FAKE="$HERE/fake-claude.sh"

WORK=$(mktemp -d "${TMPDIR:-/tmp}/usage-runner-test.XXXXXX") || exit 1
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/run" "$WORK/home" "$WORK/cfg-a" "$WORK/cfg-b"
chmod 700 "$WORK/run"

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); }
bad() { FAIL=$((FAIL + 1)); echo "FAIL: $*"; }
check() { # name, condition...
    name=$1; shift
    if "$@"; then ok; else bad "$name"; fi
}
has() { printf '%s\n' "$OUT" | grep -q -- "$1"; }
line() { printf '%s\n' "$OUT" | grep -- "^$1" | head -n 1; }
runs() { [ -f "$WORK/log" ] && wc -l <"$WORK/log" | tr -d ' ' || echo 0; }

# Clean environment: no real claude, no real runtime dir
runner() {
    env -i PATH=/usr/bin:/bin HOME="$WORK/home" XDG_RUNTIME_DIR="$WORK/run" \
        CLAUDE_USAGE_CLI="${CLI-$FAKE}" FAKE_LOG="$WORK/log" FAKE_MODE="${MODE:-ok}" \
        FAKE_SLEEP="${SLEEP:-2}" CLAUDE_USAGE_TTL="${TTL:-60}" CLAUDE_USAGE_TIMEOUT="${TMO:-60}" \
        ${CFG:+CLAUDE_CONFIG_DIR="$CFG"} sh "$SCRIPT" "$@"
}
reset_state() { rm -rf "$WORK/run/claude-usage-widget" "$WORK/log"; }

chmod +x "$FAKE"

# 1. No Claude Code
OUT=$(CLI="$WORK/nonexistent" runner poll)
check "nocli output" [ "$OUT" = "NOCLI" ]

# 2. Signed out: AUTH 1, no /usage run, nothing else
reset_state
OUT=$(MODE=signedout runner poll)
check "signed out AUTH 1" has '^AUTH 1 {"loggedIn":false'
check "signed out stops" [ "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" = "1" ]
check "signed out no run" [ "$(runs)" = "0" ]

# 3. Signed in, first poll runs /usage
reset_state
OUT=$(CFG="$WORK/cfg-a" runner poll)
check "auth on one line" has '^AUTH 0 {  "loggedIn": true,'
check "report line" has '^REPORT {"type":"assistant".*"usage_report"'
check "result line" has '^RESULT {"is_error":false'
check "no init line" sh -c "! printf '%s' \"\$1\" | grep -q '\"subtype\":\"init\"'" _ "$OUT"
check "status fresh" [ "$(line STATUS)" = "STATUS 0 0 0" ]
check "one run" [ "$(runs)" = "1" ]
check "no unsafe" sh -c "! printf '%s' \"\$1\" | grep -q '^UNSAFE'" _ "$OUT"

# 4. Second poll within the TTL reuses the report
OUT=$(CFG="$WORK/cfg-a" runner poll)
check "cached status" sh -c "printf '%s\n' \"\$1\" | grep -q '^STATUS 0 1 [0-9]'" _ "$OUT"
check "cached report" has '^REPORT '
check "still one run" [ "$(runs)" = "1" ]

# 5. Same folder through another path (trailing slash) shares the cache
OUT=$(CFG="$WORK/cfg-a/" runner poll)
check "same key for same folder" [ "$(runs)" = "1" ]

# 6. force always runs
OUT=$(CFG="$WORK/cfg-a" runner force)
check "force runs" [ "$(runs)" = "2" ]
check "force fresh" [ "$(line STATUS)" = "STATUS 0 0 0" ]

# 7. Another config folder is another account
OUT=$(CFG="$WORK/cfg-b" runner poll)
check "other account runs" [ "$(runs)" = "3" ]
check "two cache files" [ "$(ls "$WORK/run/claude-usage-widget"/*.report | wc -l | tr -d ' ')" = "2" ]

# 8. TTL 0: every poll runs
OUT=$(CFG="$WORK/cfg-a" TTL=0 runner poll)
check "ttl 0 runs" [ "$(runs)" = "4" ]

# 9. Permissions: folder 700, files 600
check "state dir 700" [ "$(stat -c %a "$WORK/run/claude-usage-widget")" = "700" ]
check "report 600" [ "$(stat -c %a "$(ls "$WORK/run/claude-usage-widget"/*.report | head -n 1)")" = "600" ]
check "no temp files left" [ -z "$(ls -A "$WORK/run/claude-usage-widget" | grep '^\.')" ]

# 10. Two widgets at once on one account: one run, the other reads it
reset_state
( CFG="$WORK/cfg-a" MODE=slow runner poll >"$WORK/out1" ) &
sleep 0.3
( CFG="$WORK/cfg-a" MODE=slow runner poll >"$WORK/out2" ) &
wait
check "concurrent single run" [ "$(runs)" = "1" ]
check "concurrent second cached" grep -q '^STATUS 0 1 ' "$WORK/out2"
check "concurrent both report" sh -c "grep -q '^REPORT ' '$WORK/out1' && grep -q '^REPORT ' '$WORK/out2'"

# 11. Timeout: STATUS 124
reset_state
OUT=$(MODE=slow SLEEP=5 TMO=1 runner poll)
check "timeout status" [ "$(line STATUS)" = "STATUS 124 0 0" ]

# 12. Fail-safe: a run with turns or cost prints UNSAFE and blocks polls
reset_state
OUT=$(MODE=unsafe runner poll)
check "unsafe reported" has '^UNSAFE '
check "unsafe marker" [ -n "$(ls "$WORK/run/claude-usage-widget"/*.unsafe 2>/dev/null)" ]
OUT=$(TTL=0 runner poll)
check "unsafe blocks poll" has '^UNSAFE '
check "unsafe no new run" [ "$(runs)" = "1" ]
OUT=$(runner force)
check "clean force clears" sh -c "! printf '%s' \"\$1\" | grep -q '^UNSAFE'" _ "$OUT"
check "marker removed" [ -z "$(ls "$WORK/run/claude-usage-widget"/*.unsafe 2>/dev/null)" ]
OUT=$(TTL=0 runner poll)
check "polls again" [ "$(runs)" = "3" ]

# 13. Hook events are counted
reset_state
OUT=$(MODE=hooks runner poll)
check "hooks counted" [ "$(line HOOKS)" = "HOOKS 1" ]

# 14. An answer without usage_report is passed through as is
reset_state
OUT=$(MODE=noreport runner poll)
check "noreport assistant" has '^REPORT {"type":"assistant"'
check "noreport status" [ "$(line STATUS)" = "STATUS 0 0 0" ]

# 14b. An inherited CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC is dropped for
# the run (it nulls the limits); the fake exits 99 if it sees it
reset_state
OUT=$(env -i PATH=/usr/bin:/bin HOME="$WORK/home" XDG_RUNTIME_DIR="$WORK/run" CLAUDE_USAGE_CLI="$FAKE" \
    FAKE_LOG="$WORK/log" CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 sh "$SCRIPT" poll)
check "nonessential var dropped" [ "$(line STATUS)" = "STATUS 0 0 0" ]

# 15. auth mode prints AUTH only
reset_state
OUT=$(runner auth)
check "auth mode" [ "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" = "1" ]
check "auth mode no run" [ "$(runs)" = "0" ]

# 16. Without XDG_RUNTIME_DIR a per-user folder in /tmp is used
reset_state
FALLBACK="/tmp/claude-usage-widget-$(id -u)"
[ -e "$FALLBACK" ] && HAD_FALLBACK=1 || HAD_FALLBACK=0
OUT=$(env -i PATH=/usr/bin:/bin HOME="$WORK/home" CLAUDE_USAGE_CLI="$FAKE" FAKE_LOG="$WORK/log" \
    CLAUDE_CONFIG_DIR="$WORK/cfg-a" CLAUDE_USAGE_TTL=0 sh "$SCRIPT" poll 2>&1)
check "no runtime dir works" has '^STATUS 0 0 0'
check "fallback dir 700" [ "$(stat -c %a "$FALLBACK")" = "700" ]
[ "$HAD_FALLBACK" = 0 ] && rm -rf "$FALLBACK"

echo "runner_test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
