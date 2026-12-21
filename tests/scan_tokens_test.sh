#!/bin/sh
# Tests for contents/scripts/scan_tokens.sh
# Runs against temporary synthetic transcripts in /var/tmp.
set -eu

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SCANNER="$SCRIPT_DIR/../contents/scripts/scan_tokens.sh"

TMP=$(mktemp -d "${TMPDIR:-/var/tmp}/scan-tokens-test.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

PASS=0
FAIL=0

assert_eq() {
    name="$1"; got="$2"; want="$3"
    if [ "$got" = "$want" ]; then
        PASS=$((PASS + 1))
    else
        echo "FAIL: $name"
        echo "  want: $want"
        echo "  got:  $got"
        FAIL=$((FAIL + 1))
    fi
}

# 1. Missing projects directory exits 0 with empty output
out=$(CLAUDE_CONFIG_DIR="$TMP/missing" sh "$SCANNER")
assert_eq "missing projects dir" "$out" ""

# 2. Empty projects directory exits 0 with empty output
mkdir -p "$TMP/empty/projects"
out=$(CLAUDE_CONFIG_DIR="$TMP/empty" sh "$SCANNER")
assert_eq "empty projects dir" "$out" ""

# 3. Normal, dedup, <synthetic>, iterations, model-after-content, bad UTF-8,
#    null line, string message, null token count, quoted usage in content, old mtime
mkdir -p "$TMP/full/projects/projA" "$TMP/full/projects/projB"
F1="$TMP/full/projects/projA/sess1.jsonl"
F2="$TMP/full/projects/projB/sess2.jsonl"
FOLD="$TMP/full/projects/projA/old.jsonl"

printf 'null\n' > "$F1"
printf 'malformed json "output_tokens"\n' >> "$F1"
printf '{"message":"plain string","timestamp":"2026-12-15T10:00:00Z","output_tokens":9}\n' >> "$F1"
# Bad UTF-8 + quoted fake usage inside content + null output_tokens
printf '{"requestId":"r1","timestamp":"2026-12-15T10:15:00Z","message":{"id":"m1","model":"claude-sonnet-4-6","content":[{"type":"text","text":"bad \377\376 \\"usage\\":{\\"input_tokens\\":999999,\\"output_tokens\\":999999}"}],"usage":{"input_tokens":10,"output_tokens":null,"cache_creation_input_tokens":5,"cache_read_input_tokens":5000}}}\n' >> "$F1"
# Duplicate message/request id should be skipped
printf '{"requestId":"r1","timestamp":"2026-12-15T10:15:01Z","message":{"id":"m1","model":"claude-sonnet-4-6","content":[],"usage":{"input_tokens":10,"output_tokens":0,"cache_creation_input_tokens":5}}}\n' >> "$F1"
# Synthetic model should be skipped
printf '{"requestId":"r2","timestamp":"2026-12-15T11:00:00Z","message":{"id":"m2","model":"<synthetic>","content":[],"usage":{"input_tokens":500,"output_tokens":500}}}\n' >> "$F1"
# Nested iterations should not be counted; cache_read excluded
printf '{"requestId":"r3","timestamp":"2026-12-15T11:30:00Z","message":{"id":"m3","model":"claude-opus-4-6","content":[],"usage":{"input_tokens":100,"output_tokens":200,"cache_creation_input_tokens":300,"cache_read_input_tokens":9000,"iterations":[{"input_tokens":999,"output_tokens":999}]}}}\n' >> "$F1"

# Second file: model key after content + timestamp after usage
printf '{"message":{"id":"m4","role":"assistant","content":[{"type":"text","text":"hi"}],"model":"claude-haiku-4-5","usage":{"input_tokens":40,"output_tokens":60}},"requestId":"r4","timestamp":"2026-12-15T11:45:00Z"}\n' > "$F2"

# Old file (> 8 days mtime) should be ignored by -mtime -8
printf '{"requestId":"r5","timestamp":"2026-12-01T10:00:00Z","message":{"id":"m5","model":"claude-opus-4-6","content":[],"usage":{"input_tokens":777,"output_tokens":777}}}\n' > "$FOLD"
touch -d "15 days ago" "$FOLD"

out=$(CLAUDE_CONFIG_DIR="$TMP/full" sh "$SCANNER" | sort)
want=$(printf '2026-12-15T10\tclaude-sonnet-4-6\t15\n2026-12-15T11\tclaude-haiku-4-5\t100\n2026-12-15T11\tclaude-opus-4-6\t600')
assert_eq "full scan + edge cases" "$out" "$want"

echo "scan_tokens_test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
