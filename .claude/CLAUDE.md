# Claude Usage Widget - Development Guide

## Project Overview

This is a KDE Plasma 6 widget that displays Claude Code usage statistics (session and weekly limits) in the taskbar.

## Architecture

The widget is **pure QML** plus one shell script:

1. **Usage and account**: `contents/scripts/usage_report.sh` asks Claude Code itself. It runs `claude auth status --json` (sign-in, e-mail, plan) and, when signed in, `claude -p "/usage" --output-format stream-json` with hooks, MCP servers, project settings and transcripts off, and prints a line protocol (`NOCLI`, `CLI`, `AUTH`, `ERROR`, `BUSY`, `UNSAFE`, `HOOKS`, `REPORT`, `RESULT`, `STDERR`, `STATUS`). Reports are shared for 60 s under a flock in `$XDG_RUNTIME_DIR/claude-usage-widget/` (must be a mode-700 folder of the user, not a link), keyed by a hash of the config folder and the account; a timeout or signal never writes the cache. Every claude call (lookup, auth status, --version, /usage) runs from the runtime folder with the auto-updater, telemetry, error reporting and bug command off, under a timeout. `which` mode is the CLI lookup `cliChecker` uses, so both agree. `contents/ui/usageparse.js` (`.pragma library`) parses that output and the report into one normalised object; `main.qml` applies it (`handleUsageRun()`, `applyUsage()`).
2. **Never read Claude Code's sign-in files.** No `.credentials.json`, no `.claude.json`, no OAuth token, no `/api/oauth/usage` with a token: Anthropic does not allow third-party tools to use or intermediate Claude.ai credentials. Use `claude auth status` and `claude -p "/usage"`. `XMLHttpRequest` is only used for the custom usage endpoint (base URL + API key).
3. **Config folder**: the `credentialsPath` setting ("Claude config folder") is only handed to the `claude` processes as `CLAUDE_CONFIG_DIR` and used for the `projects/` token-stats scan. Build commands with the helpers in `main.qml` (`claudeDirExpr()`, `claudeDirEnvPrefix()`), which fall back to `${CLAUDE_CONFIG_DIR:-$HOME/.claude}`. A trailing `.credentials.json` in an old value is stripped. User-supplied paths must go through `shQuotePath()`.
4. **Runner commands are constant**: `usagePollCmd`, `usageForceCmd`, `usageAuthCmd` in `main.qml` change only with the folder and proxy settings. `usageRunner` is a one-shot DataSource (interval 0) with an in-flight guard; `authWatcher` is polled only while signed out and changes state through `Qt.callLater` (#32).
5. **Cache**: `CacheStore.qml` keeps the last usage data in LocalStorage (SQLite), loaded through a Loader because the module can be missing (Debian/Ubuntu); without it the hidden `usageCache` config entry is used. Never write it with a shell command — see `AGENTS.md` on constant executable commands.
6. **UI**: Standard Plasma/Kirigami components

## Key Files

- `contents/ui/main.qml` - Widget logic: runner wiring, states, cache, timers, notifications
- `contents/ui/usageparse.js` - Parses the runner output, the usage report and the custom endpoint's response
- `contents/scripts/usage_report.sh` - Runs `claude auth status` and `claude -p "/usage"`
- `contents/scripts/scan_tokens.sh` - Tokens per model per hour from `projects/**/*.jsonl` (under nice/ionice, on the 15-minute token-stats timer)
- `contents/ui/CompactView.qml` - Panel (ring / text / bar / segments)
- `contents/ui/FullView.qml` - Card popup (the classic popup is in `main.qml`)
- `contents/ui/config*.qml` - Settings tabs (General, Panel, Popup, Account); `contents/config/config.qml` lists them
- `contents/ui/CacheStore.qml` - Usage cache in LocalStorage
- `contents/ui/Translations.qml` - All UI strings, 15 languages
- `contents/icons/claude.svg` - Claude logo (orange #D97757)
- `tests/` - `parse_test.qml`, `runner_test.sh` (with `fake-claude.sh`), `scan_tokens_test.sh`
- `metadata.json` - Plasma widget metadata
- `install.sh` - Installation script

## The /usage run

```
cd "$XDG_RUNTIME_DIR" && DISABLE_AUTOUPDATER=1 ENABLE_CLAUDEAI_MCP_SERVERS=false \
DISABLE_TELEMETRY=1 DISABLE_ERROR_REPORTING=1 DISABLE_BUG_COMMAND=1 \
nice -n 10 timeout -k 5 60 claude -p "/usage" --output-format stream-json --verbose \
  --no-session-persistence --settings '{"disableAllHooks":true}' --setting-sources user \
  --strict-mcp-config --safe-mode --include-hook-events </dev/null
```

Never drop the hook, MCP, persistence or setting-source flags; `tests/fake-claude.sh` fails a run without them. Do **not** set `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC` (the script unsets it): with it, Claude Code 2.1.339 returns `limits: null` unless another run fetched the limits a few minutes earlier, and it saves no measurable time. About 6 s, 180 MB, 6 s CPU per run: hence the 3-minute interval floor and the shared report. If a result shows `num_turns > 0` or `total_cost_usd > 0`, the script prints `UNSAFE`, leaves a marker that blocks polls, and the widget stops polling.

## Report Structure

The assistant line carries a top-level `usage_report` (experimental in Claude Code, parse defensively):

```json
{
  "session": {"total_cost_usd": 0, "...": "the run's own stats, not the 5-hour limit"},
  "rate_limits": {
    "limits": [
      {"kind": "weekly_all", "group": "weekly", "percent": 79, "severity": "warning", "is_active": true,
       "resets_at": "2026-12-15T16:00:00.011529+00:00", "scope": null},
      {"kind": "weekly_scoped", "group": "weekly", "percent": 6, "severity": "normal", "is_active": false,
       "resets_at": "...", "scope": {"model": {"display_name": "Fable"}, "surface": null}}
    ],
    "extra_usage": {"is_enabled": false, "monthly_limit": null, "used_credits": null, "utilization": null, "currency": null}
  }
}
```

- Classify on `kind` (`session`, `weekly_all`, anything else is a model/surface row), never on the label. `scope.surface` is an object with `display_name` (a string is accepted too).
- No `session` row: the 5-hour window has not started (0%, "Not started", no reset, no alert).
- `rate_limits` or `limits` null: no data this time, keep the cache (or "not a subscription" when `authMethod` isn't `claude.ai`). "Re-login required" only for a past `loginExpiresAt` or an authentication failure in a failed run. Rate limited only on Claude Code's own phrases ("rate limited until", "last-known usage"), never a bare "rate limit" (the /usage text has tips).
- Rows with only a `kind` (e.g. `team_weekly`) get a readable label and `scope: ""`, and stay out of `knownModels`.
- `monthly_limit` null with extra usage on: no cap ("Unlimited"). No `decimal_places`: 2, or 0 for zero-decimal currencies.
- Signed out, `claude -p` still exits 0 but prints no `usage_report`: check `claude auth status` first (exit 1, `loggedIn: false`).

## Plan Tiers

From `claude auth status --json` `planTier`:

- `pro` → "Pro"
- `max_5x` → "Max 5x"
- `max_20x` → "Max 20x"
- otherwise the capitalised `subscriptionType`

## Testing

1. Parser: `QT_QPA_PLATFORM=offscreen /usr/lib/qt6/bin/qml tests/parse_test.qml`
2. Runner: `sh tests/runner_test.sh`
   Token scan: `sh tests/scan_tokens_test.sh`
3. Install: `./install.sh`
4. Restart Plasma: `kquitapp6 plasmashell && kstart plasmashell`
5. Check logs: `journalctl --user -f | grep -i claude`

## Common Issues

- **StandardPaths not working**: Use `$HOME` environment variable instead
- **"Hide when Claude is not running" flickers**: `processChecker` must ignore the widget's own `claude` runs (filtered by arguments, and ignored while `usageRunInFlight` and for 10 s after). It runs in every visibility mode: `claudeProcessRunning` drives the 30-minute idle rate (`usageIntervalMs`)
- **Widget not updating**: run `sh contents/scripts/usage_report.sh force` by hand (prints the e-mail on the AUTH line)
- **plasmashell memory keeps growing**: look for an executable command whose text changes between runs (see `AGENTS.md`)

## Publishing

To publish to KDE Store:
1. Create a `.plasmoid` package: `zip -r claude-usage-widget.plasmoid metadata.json contents/`
2. Upload to https://store.kde.org/
