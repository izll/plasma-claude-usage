#!/bin/sh
# Scan local Claude Code session transcripts for the last 8 days and print
# per-hour, per-model token totals (input + output + cache creation, excluding
# cache reads) as tab-separated lines:
#   YYYY-MM-DDTHH<TAB><model><TAB><tokens>
#
# Runs with a fixed -mtime -8 cutoff so the command invoked by QML stays
# constant (Plasma retains every distinct executable DataSource command).
# QML sums the hourly buckets at or after (weeklyResetTime - 7 days).
#
# Uses only POSIX sh, find, grep and awk (no Python dependency).

DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects"
[ -d "$DIR" ] || exit 0

# Run at lowest I/O and CPU priority so large transcript histories never
# compete with interactive desktop work.
if command -v ionice >/dev/null 2>&1; then
    ionice -c3 -p $$ 2>/dev/null || true
fi

LC_ALL=C nice -n 19 find "$DIR" -name '*.jsonl' -mtime -8 -exec grep -ahF '"output_tokens"' {} + 2>/dev/null \
    | LC_ALL=C nice -n 19 awk '
function last_index(s, pat,   p, off, rest) {
    off = 0
    rest = s
    while ((p = index(rest, pat)) > 0) {
        off += p
        rest = substr(rest, p + 1)
    }
    return off
}
function extract_str(s, key,   pat, p, r, q) {
    pat = "\"" key "\":\""
    p = index(s, pat)
    if (!p) return ""
    r = substr(s, p + length(pat))
    q = index(r, "\"")
    return q ? substr(r, 1, q - 1) : ""
}
function extract_last_str(s, key,   pat, p, r, q) {
    pat = "\"" key "\":\""
    p = last_index(s, pat)
    if (!p) return ""
    r = substr(s, p + length(pat))
    q = index(r, "\"")
    return q ? substr(r, 1, q - 1) : ""
}
function extract_num(s, key,   pat, p, r) {
    pat = "\"" key "\":"
    p = index(s, pat)
    if (!p) return 0
    r = substr(s, p + length(pat))
    if (match(r, /^[0-9]+/)) return substr(r, RSTART, RLENGTH) + 0
    return 0
}
{
    mpos = index($0, "\"message\":{")
    if (!mpos) next
    # Use the last "usage":{ so quoted JSON inside message.content cannot shadow it
    upos = last_index($0, "\"usage\":{")
    if (!upos || upos <= mpos) next

    head = substr($0, mpos, upos - mpos)
    cpos = index(head, "\"content\":")
    mhead = cpos ? substr(head, 1, cpos) : head

    mod = extract_str(mhead, "model")
    if (mod == "") mod = extract_last_str(head, "model")
    if (mod == "" || mod == "<synthetic>") next

    # Read timestamp and requestId outside message.content
    tail = substr($0, upos)
    pre = substr($0, 1, mpos - 1)
    ts = extract_str(tail, "timestamp")
    if (length(ts) < 13) ts = extract_str(pre, "timestamp")
    if (length(ts) < 13) next

    mid = extract_str(mhead, "id")
    if (mid == "") mid = extract_last_str(head, "id")
    rid = extract_str(pre, "requestId")
    if (rid == "") rid = extract_str(tail, "requestId")
    k = mid rid
    if (k != "") {
        if (k in seen) next
        seen[k] = 1
    }

    # Drop nested iterations array inside usage before reading top-level totals
    usub = tail
    ipos = index(usub, "\"iterations\":")
    if (ipos) usub = substr(usub, 1, ipos)

    n = extract_num(usub, "input_tokens") + extract_num(usub, "output_tokens") + extract_num(usub, "cache_creation_input_tokens")
    if (n > 0) {
        h = substr(ts, 1, 13)
        tot[h "\t" mod] += n
    }
}
END {
    for (k in tot) print k "\t" tot[k]
}
'
