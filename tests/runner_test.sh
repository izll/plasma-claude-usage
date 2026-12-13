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
        ${CFG:+CLAUDE_CONFIG_DIR="$CFG"} ${FAKE_EMAIL:+FAKE_EMAIL="$FAKE_EMAIL"} sh "$SCRIPT" "$@"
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

reports() { ls "$WORK/run/claude-usage-widget"/*.report 2>/dev/null | wc -l | tr -d ' '; }
temps() { ls -A "$WORK/run/claude-usage-widget" 2>/dev/null | grep -c '^\.'; }

# 17. A timeout writes no report into the shared cache (review #1)
reset_state
OUT=$(MODE=slow SLEEP=5 TMO=1 runner poll)
check "timeout no cache" [ "$(reports)" = "0" ]
check "timeout no temp files" [ "$(temps)" = "0" ]
OUT=$(runner poll)
check "after timeout a fresh run" [ "$(line STATUS)" = "STATUS 0 0 0" ]

# 18. Stopped with SIGTERM during the run: no report, no temp files (review #1)
reset_state
CFG="$WORK/cfg-a" MODE=slow SLEEP=2 runner poll >"$WORK/out-term" &
RPID=$!
sleep 0.7
# runner() is a subshell running env -i sh: signal the sh script itself
SPID=$(pgrep -f "sh $SCRIPT poll" | head -n 1)
[ -n "$SPID" ] && kill -TERM "$SPID"
wait "$RPID" 2>/dev/null
check "term no report" [ "$(reports)" = "0" ]
check "term no temp files" [ "$(temps)" = "0" ]
check "term no status" sh -c "! grep -q '^STATUS 0' '$WORK/out-term'"

# 19. A result without num_turns / total_cost_usd is unknown, not UNSAFE (review #2)
reset_state
OUT=$(MODE=nocost runner poll)
check "missing cost not unsafe" sh -c "! printf '%s' \"\$1\" | grep -q '^UNSAFE'" _ "$OUT"
check "missing cost no marker" [ -z "$(ls "$WORK/run/claude-usage-widget"/*.unsafe 2>/dev/null)" ]

# 20. An older claude rejecting a flag: STDERR line, sanitised (review #3c)
reset_state
OUT=$(MODE=badflag runner poll)
check "stderr line" has "^STDERR error: unknown option '--safe-mode'"
check "stderr token masked" sh -c "! printf '%s' \"\$1\" | grep -q 'SECRET'" _ "$OUT"
check "badflag status" [ "$(line STATUS)" = "STATUS 1 0 0" ]

# 21. The assistant line with usage_report is kept, not the first one (review #3e)
reset_state
OUT=$(MODE=twoassist runner poll)
check "usage_report line kept" has '^REPORT .*"usage_report"'
check "one report line" [ "$(printf '%s\n' "$OUT" | grep -c '^REPORT ')" = "1" ]

# 22. The state folder must be ours, not a link (review #4)
reset_state
mkdir -p "$WORK/elsewhere"
ln -s "$WORK/elsewhere" "$WORK/run/claude-usage-widget"
OUT=$(runner poll)
check "symlinked state refused" has '^ERROR '
check "nothing written through link" [ -z "$(ls -A "$WORK/elsewhere")" ]
check "no run through link" [ "$(runs)" = "0" ]
rm -f "$WORK/run/claude-usage-widget"
mkdir -m 755 "$WORK/run/claude-usage-widget"
OUT=$(runner poll)
check "own folder tightened" [ "$(stat -c %a "$WORK/run/claude-usage-widget")" = "700" ]
check "own folder works" [ "$(line STATUS)" = "STATUS 0 0 0" ]

# 23. Another account in the same folder gets its own report (review #8)
reset_state
OUT=$(CFG="$WORK/cfg-a" runner poll)
OUT=$(CFG="$WORK/cfg-a" FAKE_EMAIL=other@example.invalid runner poll)
check "account keyed" [ "$(reports)" = "2" ]
check "account runs" [ "$(runs)" = "2" ]
check "account not in clear" sh -c "! grep -rq 'example.invalid' '$WORK/run/claude-usage-widget' && ! ls '$WORK/run/claude-usage-widget' | grep -q example"

# 24. which mode and the lookup order (review #7): PATH first, then ~/.local/bin
reset_state
mkdir -p "$WORK/bin" "$WORK/home/.local/bin"
ln -sf "$FAKE" "$WORK/bin/claude"
OUT=$(env -i PATH="$WORK/bin:/usr/bin:/bin" HOME="$WORK/home" XDG_RUNTIME_DIR="$WORK/run" sh "$SCRIPT" which)
check "which on PATH" [ "$OUT" = "CLI $WORK/bin/claude" ]
ln -sf "$FAKE" "$WORK/home/.local/bin/claude"
OUT=$(env -i PATH="/usr/bin:/bin" HOME="$WORK/home" XDG_RUNTIME_DIR="$WORK/run" sh "$SCRIPT" which)
check "which in ~/.local/bin" [ "$OUT" = "CLI $WORK/home/.local/bin/claude" ]
OUT=$(env -i PATH="/usr/bin:/bin" HOME="$WORK/home" XDG_RUNTIME_DIR="$WORK/run" CLAUDE_USAGE_HOME_LOOKUP=0 sh "$SCRIPT" which)
check "which none" [ "$OUT" = "NOCLI" ]

# 25. auth status runs in the safe environment and folder (review #6): the
# fake exits 97 otherwise, so AUTH 0 proves it
reset_state
OUT=$(runner auth)
check "auth safe env" has '^AUTH 0 '

# 26. install.sh leaves no removed files behind (review #10)
INST="$WORK/inst/.local/share/plasma/plasmoids/org.kde.plasma.claudeusage"
mkdir -p "$INST/contents/scripts"
echo stale >"$INST/contents/scripts/fetch_usage.sh"
env -i PATH=/usr/bin:/bin HOME="$WORK/inst" bash "$HERE/../install.sh" >/dev/null 2>&1
check "install removes stale script" [ ! -e "$INST/contents/scripts/fetch_usage.sh" ]
check "install copies runner" [ -f "$INST/contents/scripts/usage_report.sh" ]
check "install copies metadata" [ -f "$INST/metadata.json" ]

echo "runner_test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
