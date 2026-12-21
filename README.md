# Claude Usage Widget

A KDE Plasma 6 widget that displays your Claude Code usage statistics in the taskbar.

![Popup](screenshots/popup.png)

## Features

- **4 Panel Styles**: Ring (anti-aliased progress rings), Text (percentage + dot), Bar (vertical bars with time marker), Segments (five-step gauge + number)
  ![Panel](screenshots/panel.png)
- **Panel Customization**: Metrics size (100–300%), ring center (percent, Claude logo, or logo + percent) with adjustable logo size, 5h/7d window labels, panel margin and icon size
- **Show Remaining**: Optionally show how much of each limit is left instead of how much is used
- **Daily Target**: Optional "Today" meter for spreading the weekly limit over your workdays (Mon–Fri, Sun–Thu or every day): it starts at 0% each day and reaches 100% when weekly usage reaches an even share of the weekly limit up to the end of today (e.g. 40% on the second of five workdays)
- **Time-Proportional Coloring**: Colors based on elapsed time vs usage ratio (configurable, can switch to fixed 50/80/100% thresholds), plus a dashed even-pace line in the 7-day trend. A model limit with its own window is coloured against that window
- **Card Popup**: Modern card-based popup with configurable card order and visibility (via settings)
  - Account info, session & weekly usage rings, per-model breakdown (the limit that applies now marked with an accent dot, and a model's own reset time when it differs), a tokens-by-model pie chart from your local Claude Code sessions (can be turned off on the Popup tab), extra usage (in your account's currency, "Unlimited" without a monthly cap), token stats, trend chart, installations, quick links
- **Classic Popup**: Traditional layout with progress bars (switchable in settings)
- **Desktop Notifications**: Alerts when usage crosses thresholds (50/80/95% session, 95% weekly, quota reset)
- **Update Checker**: Orange dot on panel icon when a new Claude Code version is available
- **Claude Service Status**: A status dot in the popup header (green when operational), plus a card in the popup and a red dot on the panel icon while Claude Code or the Claude API is degraded or down on [status.claude.com](https://status.claude.com) (can be turned off)
- **Widget Update Notice**: Green badge in the popup when a newer version of the widget is on the KDE Store, opening "Get New Widgets"
- **Process Visibility**: Hide widget or usage when Claude is not running
- **Configurable Refresh**: Default 5 min polling (adjustable in settings)
- **Smart Rate Limit Handling**: Backs off (15/30/60 min) when the usage is rate limited, keeping the last data on screen
- **Local Cache**: Remembers last data on restart (up to 24h)
- **Stale Detection**: Widget dims when data is outdated
- **Error Handling**: Clear messages when not logged in, the sign-in expired (with a Sign in button), Claude Code is not installed or too old, a re-login is needed, or rate limited
- **No Token Access**: Usage and account details come from Claude Code itself (`claude -p "/usage"`, `claude auth status`); the widget never reads your sign-in files (see [Privacy & compliance](#privacy--compliance))
- **Custom Usage Endpoint**: Optional proxy/gateway with custom base URL and API key
- **Proxy Support**: Optional HTTP or HTTPS proxy for the usage (SOCKS5 for the widget's other requests) (Account tab)
- **Multiple Accounts**: Point a widget at another Claude config folder
- **Configurable Background Opacity**: Adjustable transparency for desktop placement
- **15 Languages**: EN, HU, DE, FR, ES, IT, PT, RU, PL, NL, TR, JA, KO, ZH-CN, ZH-TW
- **No Dependencies**: Pure QML and two small shell scripts, no Python required

## Requirements

- KDE Plasma 6.0 or later
- Claude Code CLI installed and signed in with a Claude subscription (Pro, Max, Team or Enterprise), a version whose `claude -p "/usage"` reports `usage_report` (tested with 2.1.339)
- `flock`, `timeout`, `nice` and `sha256sum` (util-linux and coreutils, present on every Linux desktop)

## Installation

### From KDE Store

1. Right-click on your panel
2. Select "Add Widgets..."
3. Click "Get New Widgets..." > "Download New Plasma Widgets..."
4. Search for "Claude Usage"
5. Click Install

### Manual Installation

```bash
kpackagetool6 -t Plasma/Applet -i claude-usage-widget.plasmoid
```

### From Source

```bash
git clone https://github.com/izll/plasma-claude-usage.git
cd claude-usage-widget
kpackagetool6 -t Plasma/Applet -i .
```

## Usage

1. Make sure you're signed in to Claude Code (`claude auth status` in a terminal; `claude auth login` to sign in)
2. Add the widget to your panel
3. Click the widget to see detailed usage statistics

## Configuration

Right-click the widget and select **Configure...** to open the settings. They are grouped into tabs:

- **General**: language, refresh interval, notifications, update checks, service status, colors, visibility when Claude is not running
- **Panel**: style, what to show, layout, metrics size, margin, ring center and logo size, window labels, icon
- **Popup**: card or classic style, scrolling, desktop background opacity, card order, quick links
- **Account**: Claude config folder, custom usage endpoint, proxy

The refresh interval is at least 3 minutes when the usage comes from Claude Code: every refresh starts Claude Code for a few seconds. While no Claude Code process is running, only your other devices can change the usage, so the widget then refreshes every 30 minutes at most; it fetches at once when Claude Code starts, and **Refresh** always does.

### Claude Config Folder (optional)

By default the widget uses Claude Code's own account: `$CLAUDE_CONFIG_DIR` when it is set, else `~/.claude` — no configuration needed.

Because plasmashell does not inherit your shell environment, `$CLAUDE_CONFIG_DIR` is only visible to the widget if it was exported before your session started. If it wasn't, or if you use a second account, set the folder explicitly:

| Setting | Description |
|---|---|
| **Claude config folder** | The folder Claude Code keeps that account in, e.g. `~/work-claude` |

A leading `~` is expanded; `$VARIABLES` inside the value are not. A value from an older version that ends in `/.credentials.json` is read as its folder; the widget does not open that file.

The folder is passed as `CLAUDE_CONFIG_DIR` to every `claude` process the widget starts (the usage run, `claude auth status`, the **Open Claude** and **Sign in** buttons) and used for the `projects/` scan behind today's token stats and the tokens-by-model pie, so pointing the widget at a second account moves the whole popup to that account.

Leave the field empty to go back to the default behaviour.

### Custom Usage Endpoint (optional)

If you use a custom API proxy or gateway, the widget can skip Claude Code entirely and call your endpoint with an API key instead.

| Setting | Description |
|---|---|
| **Base URL** | Your proxy URL, e.g. `https://your-proxy.example.com` |
| **API key** | Your `ANTHROPIC_API_KEY` |

> **Note:** The widget calls `/api/oauth/usage`, not the standard `/v1/messages` endpoint. Use the root URL without any path suffix — e.g. `https://api.anthropic.com`, not `https://api.anthropic.com/v1`.

When a base URL is configured, the widget authenticates with `x-api-key`. Leave the Base URL field empty to get the usage from Claude Code again.

### Proxy (optional)

Claude Code takes an HTTP or HTTPS proxy, so an `http://` or `https://` value is passed to it as `HTTPS_PROXY`. A SOCKS proxy (`socks5h://...`) only applies to the widget's own `curl` requests (service status, update checks); for the usage, export `HTTPS_PROXY` in your session instead.

## How It Works

The widget asks Claude Code for the usage, the same numbers `/usage` shows in a Claude Code session:

1. `contents/scripts/usage_report.sh` finds `claude` (on `PATH`, in `~/.local/bin`, or through a login shell) and runs `claude auth status --json` for the sign-in, the e-mail and the plan. Signed out, it stops here.
2. Signed in, it runs `claude -p "/usage" --output-format stream-json` and passes on the `usage_report` Claude Code prints. `/usage` is a local command: it sends no prompt, uses no turns and costs nothing. The run has hooks, MCP servers, project settings and session transcripts turned off (`--settings '{"disableAllHooks":true}' --setting-sources user --strict-mcp-config --safe-mode --no-session-persistence`), runs from `$XDG_RUNTIME_DIR` under `nice` with a 60-second timeout, and takes about 6 seconds and 180 MB for that time.
3. The report is kept for 60 seconds in `$XDG_RUNTIME_DIR/claude-usage-widget/` (a folder of your own, mode 700; without `XDG_RUNTIME_DIR`, `/tmp/claude-usage-widget-<uid>`), named after a hash of the config folder and the account, so several widgets on one account share one run per refresh and another account never sees it. A run that times out or is stopped leaves no report behind.
4. `contents/ui/usageparse.js` turns the report into the session, weekly and per-model limits, their reset times, severity and the limit that applies now, and the extra usage.

If a run ever reports turns or cost, the script stops every further run and the widget says "Claude Code's /usage output changed. Update the widget." until the Refresh button finds a clean run again.

### Data Source

`claude -p "/usage"` prints one JSON line per event. The widget uses the assistant line's top-level `usage_report`:

```json
{
  "rate_limits": {
    "limits": [
      {"kind": "session",       "percent": 14, "resets_at": "...", "severity": "normal",  "is_active": false, "scope": null},
      {"kind": "weekly_all",    "percent": 79, "resets_at": "...", "severity": "warning", "is_active": true,  "scope": null},
      {"kind": "weekly_scoped", "percent": 6,  "resets_at": "...", "severity": "normal",  "is_active": false,
       "scope": {"model": {"display_name": "Fable"}, "surface": null}}
    ],
    "extra_usage": {"is_enabled": false, "monthly_limit": null, "used_credits": null, "utilization": null, "currency": null}
  }
}
```

Rows are classified on `kind`. Without a `session` row the 5-hour window has not started: the widget shows 0% and "Not started". Claude Code marks `usage_report` as experimental, so its shape may change; the widget then keeps the last data and says so.

The custom usage endpoint still uses the older shape (`GET <base URL>/api/oauth/usage` with `x-api-key` and `anthropic-beta: oauth-2025-04-20`).

## Privacy & Compliance

Anthropic's [legal and compliance page](https://code.claude.com/docs/en/legal-and-compliance) does not allow third-party tools to route requests through Claude.ai plan credentials or to collect, store or intermediate Claude.ai credentials and session tokens, and Claude Code's troubleshooting docs list "a program other than Claude Code that can use your saved login, such as a tool that shows your usage" as a cause of repeated logouts. Earlier versions read `.credentials.json` and called the usage API with your OAuth token. This version doesn't:

- It never reads `.credentials.json` or `.claude.json`, and never handles a token. Usage and account details come from unmodified Claude Code, run on your machine under your own sign-in, through its documented `-p` mode and `auth status` command.
- `/usage` sends no prompt and costs nothing; the widget checks that on every run (no turns, zero cost) and stops if that ever changes.
- Nothing is written to your Claude Code history: no transcript (`--no-session-persistence`), no hooks, no MCP servers.
- The kept report (limits and percentages, no tokens) lives in `$XDG_RUNTIME_DIR`, readable only by you, and is gone after a reboot. The widget's own cache holds the same numbers, your plan name and the trend samples.
- Nothing is sent anywhere except by Claude Code itself to Anthropic, and the optional status, Claude Code version and KDE Store checks.

The widget does run `/usage` on a timer (every 5 minutes by default, 3 at least, 30 while Claude Code is not running). That is automated use of Claude Code; if in doubt, raise the interval.

## Troubleshooting

### "Not logged in" or "Sign-in expired" error

Claude Code is not signed in for the folder the widget uses. Check and sign in:
```bash
claude auth status
claude auth login
```
The popup's **Sign in** button runs `claude auth login` in a terminal: the one set in System Settings > Default Applications (kitty, Alacritty, Ghostty, foot, WezTerm or xterm), otherwise the first of Konsole, GNOME Terminal, Xfce Terminal and xterm. **Open Claude** and the update button use the same terminal. While signed out the widget checks `claude auth status` every minute, so the usage comes back by itself. With a **Claude config folder** set, sign in with `CLAUDE_CONFIG_DIR=<that folder> claude auth login`.

### "Claude Code not installed" error

The widget runs Claude Code to get the usage. [Install it](https://code.claude.com/docs/en/setup); `claude` must be on `PATH`, in `~/.local/bin` or `~/.claude/local`, or found by `bash -lc 'command -v claude'` (looked for in that order).

### "Re-login required" error

Claude Code's sign-in has run out or was refused (`claude auth status` shows an expiry in the past, or the run failed with an authentication error). Open Claude Code and run `/login`; the popup's **Open Claude** button opens it.

### "Claude Code is too old to report usage" error

Your Claude Code prints no `usage_report`, has no `auth status`, or rejects one of the flags the widget uses. Update it with `claude update` (or the popup's **Update** button).

### "Usage needs a Claude subscription sign-in" error

Claude Code is signed in with an API key or a cloud provider, which have no subscription limits. Sign in with your Claude account: `claude auth login`.

### "Claude Code's /usage output changed" error

A `/usage` run reported turns or cost, so the widget stopped running it. Update the widget. The **Refresh** button tries once more and resumes polling if the run is clean.

### "Network error - showing cached data"

Claude Code could not fetch the usage this time (offline, a timeout, or a report without limits), or the widget's state folder is not private (logged as `ERROR`). The widget keeps the last data, dims it when it gets old, and tries again at the next refresh.

### "Rate limited" error

Claude Code reported the usage fetch as rate limited ("rate limited until", "last-known usage"). The widget keeps the last data and tries again after 15, 30, then 60 minutes; with a custom endpoint it follows `retry-after` (else 5/10/15 min).

### "Invalid API key" error

The API key in the widget settings is wrong or revoked. Open **Configure...** and update it.

### "Endpoint not found — check base URL" error

The base URL in the widget settings doesn't point to a valid API. Make sure you're using the root URL without `/v1`, e.g. `https://api.anthropic.com`.

### Widget shows 0%

- A session at 0% with "Not started" is normal: no 5-hour window is running
- Click the refresh button in the popup
- Check logs: `journalctl --user -f | grep -i claude`
- Run the script by hand: `sh ~/.local/share/plasma/plasmoids/org.kde.plasma.claudeusage/contents/scripts/usage_report.sh force` (it prints your e-mail on the `AUTH` line)

## File Structure

```
claude-usage-widget/
├── metadata.json              # Widget metadata
├── install.sh                 # Installation script
├── contents/
│   ├── config/
│   │   ├── config.qml         # Settings tabs
│   │   └── main.xml           # Configuration schema
│   ├── scripts/
│   │   ├── usage_report.sh    # Runs claude auth status and claude -p "/usage"
│   │   └── scan_tokens.sh     # Tokens per model per hour from local transcripts
│   ├── ui/
│   │   ├── main.qml           # Core logic, data, runner wiring
│   │   ├── usageparse.js      # Parses the usage report and the runner output
│   │   ├── CompactView.qml    # Panel representation (text/bar/ring/segments)
│   │   ├── FullView.qml       # Card popup with drag & drop
│   │   ├── UsageRing.qml      # Anti-aliased progress ring component
│   │   ├── SegmentMeter.qml   # Five-segment gauge (segments panel style)
│   │   ├── CacheStore.qml     # Usage cache in LocalStorage (SQLite)
│   │   ├── ServiceStatusCard.qml # status.claude.com problem card
│   │   ├── ServiceStatusDot.qml  # status dot in the popup header
│   │   ├── ModelRow.qml       # Model breakdown row component
│   │   ├── ActiveLimitDot.qml # Accent dot for the limit that applies now
│   │   ├── TokenPie.qml       # Tokens-by-model pie chart
│   │   ├── TrendChart.qml     # 7-day trend chart component
│   │   ├── configGeneral.qml  # Settings: General tab
│   │   ├── configPanel.qml    # Settings: Panel tab
│   │   ├── configPopup.qml    # Settings: Popup tab
│   │   ├── configAccount.qml  # Settings: Account tab
│   │   └── Translations.qml   # i18n (15 languages)
│   └── icons/
│       ├── claude.svg         # Claude logo (orange)
│       └── claude-tile.svg    # Claude tile icon
├── tests/
│   ├── parse_test.qml         # usageparse.js tests (offscreen qml)
│   ├── fixtures.js            # Sanitised report shapes for parse_test.qml
│   ├── runner_test.sh         # usage_report.sh tests
│   ├── scan_tokens_test.sh    # scan_tokens.sh tests
│   └── fake-claude.sh         # claude stand-in for runner_test.sh
└── screenshots/               # Preview images
```

## License

GPL-3.0-or-later

## Author

izll

## Changelog

See [CHANGELOG.md](CHANGELOG.md) for a detailed version history.
