import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.components as PlasmaComponents
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasma5support as Plasma5Support
import org.kde.plasma.core as PlasmaCore
import "usageparse.js" as UsageParse

PlasmoidItem {
    id: root

    // Translations
    Translations {
        id: i18n
        currentLanguage: Plasmoid.configuration.language || "system"
    }

    property real sessionUsagePercent: 0
    property real weeklyUsagePercent: 0
    property real sonnetWeeklyPercent: 0
    property real opusWeeklyPercent: 0
    property string lastUpdate: ""
    property string planName: ""
    property string sessionReset: ""
    property string weeklyReset: ""
    property string errorMsg: ""
    property string apiKey: ""
    property string baseUrl: ""
    property bool isLoading: false
    property var sessionResetTime: null
    property var weeklyResetTime: null
    property bool hasSonnetData: false
    property bool hasOpusData: false
    property var modelLimits: []
    property var parsedQuickLinks: []

    function isModelShownInPanel(modelLabel) {
        var shown = (Plasmoid.configuration.showModelLimits || "").toString()
        if (!shown) return false
        var list = shown.split(",")
        for (var i = 0; i < list.length; i++) {
            if (list[i].trim() === modelLabel) return true
        }
        return false
    }

    function reloadQuickLinks() {
        try { parsedQuickLinks = JSON.parse(Plasmoid.configuration.quickLinks || "[]") }
        catch (e) { parsedQuickLinks = [] }
    }

    Connections {
        target: Plasmoid.configuration
        function onQuickLinksChanged() { root.reloadQuickLinks() }
    }

    property bool claudeRunning: true
    readonly property bool showUsageStats: {
        var vis = Plasmoid.configuration.processVisibility || "always"
        return vis === "always" || root.claudeRunning
    }

    property bool hasTokenError: false
    property bool hasRateLimitError: false
    property bool hasNetworkError: false
    // An error can be known with errorMsg empty (token, rate limit, network)
    readonly property bool hasKnownError: root.errorMsg !== "" || root.hasTokenError
        || root.hasRateLimitError || root.hasNetworkError
    // Claude Code has no usable sign-in: never signed in, signed out, or the
    // sign-in ran out (`claude auth status` then reports loggedIn false with
    // a past loginExpiresAt). The popup offers a "Sign in" button and
    // authWatcher picks the new sign-in up by itself.
    property bool signedOut: false
    property string loginEndedReason: ""
    // A sign-in worked since the widget started, so losing it is notified
    property bool wasSignedIn: false
    // usage_report.sh is running (one run at a time), and when the last one
    // ended: processChecker ignores claude processes meanwhile (our own run).
    property bool usageRunInFlight: false
    property double usageRunEndedAt: 0
    // A /usage run took turns or cost money: polling stops (see usage_report.sh)
    property bool usageUnsafe: false
    // No session row in the report: the 5-hour window has not started
    property bool sessionIdle: false
    property int rateLimitRetryCount: 0
    property int rateLimitRetryMs: 0
    property double lastFetchTime: 0
    property double lastSuccessTime: 0
    property bool isStale: false
    readonly property int minFetchIntervalMs: 55000
    readonly property int staleThresholdMs: root.hasRateLimitError && root.rateLimitRetryMs > 0
        ? root.rateLimitRetryMs + 60000
        : root.usageIntervalMs * 3

    // signedOut is part of authWatcher's connectedSources, and both functions
    // are called from data handlers, so the flag changes after the delivery
    // (see authWatcher).
    function markSignedOut(reason, notify) {
        root.loginEndedReason = reason || ""
        root.wasSignedIn = false
        root.accountEmail = ""
        root.errorMsg = root.loginEndedReason === "time_limit" ? i18n.tr("Sign-in expired") : i18n.tr("Not logged in")
        root.isLoading = false
        if (notify) sendNotification(root.errorMsg, root.signInHint)
        // A pending rate limit no longer matters, and its state would keep the
        // error box (and the Sign in button) hidden. signedOut is set first so
        // authWatcher stays connected throughout.
        Qt.callLater(function() {
            root.signedOut = true
            root.hasRateLimitError = false
            root.rateLimitRetryCount = 0
            root.rateLimitRetryMs = 0
        })
    }

    function markSignedIn() {
        if (root.signedOut) Qt.callLater(function() { root.signedOut = false })
        root.loginEndedReason = ""
        root.wasSignedIn = true
    }

    readonly property string signInHint: root.showCliMissing
        ? i18n.tr("This widget shows Claude Code's usage. Install Claude Code and sign in to it; the desktop app's sign-in is separate.")
        : i18n.tr("Sign in to Claude Code to see usage. The desktop app's sign-in is separate.")
    // Shown instead of errorMsg while signed out without the Claude Code CLI
    readonly property string errorTitle: root.signedOut && root.showCliMissing
        ? i18n.tr("Claude Code not installed") : root.errorMsg

    // Claude Code CLI on PATH, looked up through a login shell like the
    // terminal buttons use. Checked at startup and, while it is missing,
    // every 5 minutes, so installing it is noticed without a restart. The
    // usage itself comes from the CLI (usage_report.sh prints NOCLI without
    // it), as do signing in and the terminal buttons.
    property bool cliChecked: false
    property bool claudeCliMissing: false
    readonly property bool showCliMissing: root.claudeCliMissing && !root.baseUrl
    readonly property string claudeInstallUrl: "https://code.claude.com/docs/en/setup"

    Plasma5Support.DataSource {
        id: cliChecker
        engine: "executable"
        interval: 300000
        // The runner's own lookup (PATH, ~/.local/bin, ~/.claude/local, a
        // login shell), so this check and the usage run never disagree
        connectedSources: !root.cliChecked || root.claudeCliMissing
            ? [root.usageWhichCmd] : []

        // Both flags feed connectedSources, so they change after the
        // delivery (see authWatcher).
        onNewData: function(sourceName, data) {
            var missing = (data["stdout"] || "").trim().indexOf("CLI ") !== 0
            if (missing && !root.claudeCliMissing) console.log("Claude Usage: Claude Code CLI not found")
            Qt.callLater(function() {
                root.cliChecked = true
                root.claudeCliMissing = missing
            })
        }
    }

    // v2.0: dynamic model breakdown, trend history, account email, update check
    property var modelUsage: []
    property var usageSamples: []
    property string accountEmail: ""
    property string latestVersion: ""
    readonly property bool updateAvailable: Plasmoid.configuration.enableUpdateCheck !== false
        && root.claudeVersion !== "" && root.latestVersion !== ""
        && isNewerVersion(root.latestVersion, root.claudeVersion)
    readonly property bool metricsVisible: root.errorMsg === "" || root.hasTokenError || root.hasRateLimitError || root.hasNetworkError

    property var tokenStats: []
    property var modelTokenBuckets: []  // [{hour, model, tokens}] from scan_tokens.sh (-mtime -8)
    property var modelTokens: []  // [{name, tokens, share}] - local per-model tokens in the weekly window
    // Popup tab "Token chart": off hides the pie and skips the transcript scan behind it.
    readonly property bool showTokenPie: Plasmoid.configuration.showTokenPie !== false
    onShowTokenPieChanged: {
        if (root.showTokenPie) {
            scanModelUsage()
        } else {
            root.activeModelScanCmd = ""
            root.modelTokenBuckets = []
            root.modelTokens = []
        }
    }
    property string activeModelScanCmd: ""
    readonly property var pieColors: [
        "#D97757", "#6C9BD1", "#7FB069", "#B983D8", "#E0C060",
        "#5BB5A2", "#E07A9A", "#A89070", "#7B8CDE", "#D49A6A"
    ]
    function pieColor(index) {
        if (index < root.pieColors.length) return root.pieColors[index]
        return Qt.hsla(((index - root.pieColors.length) * 0.61803398875) % 1, 0.55, 0.58, 1.0).toString()
    }
    onWeeklyResetTimeChanged: rebuildModelTokens()
    property bool sessionActive: false  // is_active: the limit that binds right now
    property bool weeklyActive: false
    property string sessionSeverity: ""  // server-side level from the limits array, e.g. "normal"
    property string weeklySeverity: ""

    // v2.1: time-aware coloring, extra usage, installations, notifications
    property double nowTick: Date.now()
    readonly property real sessionTimePct: elapsedPct(root.sessionResetTime, 18000000)
    readonly property real weeklyTimePct: elapsedPct(root.weeklyResetTime, 604800000)
    readonly property bool showDailyTarget: Plasmoid.configuration.showDailyTarget === true
    readonly property var dailyTarget: root.showDailyTarget
        ? computeDailyTarget(root.weeklyResetTime, root.weeklyUsagePercent, root.usageSamples,
                             Plasmoid.configuration.dailyTargetDays || "mon-fri", root.nowTick)
        : null
    // Today's usage against today's allowance: 0% at the start of the day,
    // 100% when weekly usage reaches the target for the end of today
    readonly property real dailyTargetPct: root.dailyTarget ? root.dailyTarget.pct : 0
    // An idle day off (target reached, nothing used today) shows a dash
    readonly property bool dailyTargetIdle: root.dailyTarget !== null && root.dailyTarget.idle
    readonly property real dailyTargetShown: root.dailyTargetIdle ? 0 : root.shown(root.dailyTargetPct)
    readonly property string dailyTargetNumber: root.dailyTargetIdle ? "\u2014" : Math.round(root.dailyTargetShown).toString()
    readonly property string dailyTargetText: root.dailyTargetNumber + (root.dailyTargetIdle ? "" : "%")
    readonly property color dailyTargetColor: root.dailyTargetIdle ? Kirigami.Theme.disabledTextColor
        : root.getUsageColor(root.dailyTargetPct, 100)
    property bool extraEnabled: false
    property real extraUsedCents: 0
    property real extraLimitCents: 0
    property string extraCurrency: "USD"
    property int extraDecimals: 2
    property string extraDisabledReason: ""  // e.g. "out_of_credits"; empty when enabled or turned off by the user (custom endpoint only)
    property bool extraUnlimited: false  // extra usage on without a monthly cap
    readonly property bool extraVisible: root.extraEnabled || (root.extraDisabledReason !== "" && root.extraLimitCents > 0)
    readonly property real extraPercent: root.extraLimitCents > 0 ? root.extraUsedCents / root.extraLimitCents * 100 : 0
    readonly property string extraLimitText: root.extraUnlimited ? i18n.tr("Unlimited") : root.formatMoney(root.extraLimitCents)
    property var installations: []
    property var alertedThresholds: ({})

    // Cache. Saving it must not run a process: it used to be written with
    // `echo '<json>' > file`, so every save was a new executable source named
    // after the whole JSON (12-20 KB with the trend samples), and
    // plasma5support keeps every source name it has seen as a property of each
    // DataSource in plasmashell, which grew by megabytes per save.
    //
    // It lives in LocalStorage (SQLite), shared by the instances that show the
    // same account (the key follows the old per-instance file rule). Without
    // the LocalStorage module it falls back to a hidden config entry, which
    // 2.5.2 used. The old cache file is still read once, to carry it over.
    Loader {
        id: cacheStoreLoader
        source: "CacheStore.qml"
        onLoaded: item.dbName = "ClaudeUsageWidget"
    }
    readonly property var cacheStore: cacheStoreLoader.status === Loader.Ready ? cacheStoreLoader.item : null
    readonly property string cacheKey: root.configuredClaudePath ? "cache-" + Plasmoid.id : "cache"
    property string lastSavedCache: ""

    // The config copy is only needed without LocalStorage
    function dropConfigCache() {
        if ((Plasmoid.configuration.usageCache || "") !== "" || (Plasmoid.configuration.usageCacheTime || "") !== "") {
            Plasmoid.configuration.usageCache = ""
            Plasmoid.configuration.usageCacheTime = ""
        }
    }

    function applyCache(cache, timestamp) {
        var age = Date.now() - (timestamp || 0)
        if (age >= 86400000) {
            console.log("Claude Usage: Cache too old, ignoring")
            return
        }
        root.sessionUsagePercent = cache.session || 0
        root.weeklyUsagePercent = cache.weekly || 0
        root.sonnetWeeklyPercent = cache.sonnet || 0
        root.opusWeeklyPercent = cache.opus || 0
        root.hasSonnetData = cache.hasSonnet || false
        root.hasOpusData = cache.hasOpus || false
        if (cache.modelLimits) {
            root.modelLimits = cache.modelLimits
        } else {
            var legacyLimits = []
            if (cache.hasSonnet) legacyLimits.push({ label: "Sonnet", percent: cache.sonnet || 0 })
            if (cache.hasOpus) legacyLimits.push({ label: "Opus", percent: cache.opus || 0 })
            root.modelLimits = legacyLimits
        }
        root.modelUsage = cache.models || []
        root.sessionActive = cache.sessionActive || false
        root.sessionIdle = cache.sessionIdle || false
        root.weeklyActive = cache.weeklyActive || false
        root.sessionSeverity = cache.sessionSeverity || ""
        root.weeklySeverity = cache.weeklySeverity || ""
        root.usageSamples = cache.samples || []
        root.extraEnabled = cache.extraEnabled || false
        root.extraUsedCents = cache.extraUsed || 0
        root.extraLimitCents = cache.extraLimit || 0
        root.extraCurrency = String(cache.extraCurrency || "USD").toUpperCase()
        root.extraDecimals = typeof cache.extraDecimals === "number" ? cache.extraDecimals : 2
        root.extraDisabledReason = cache.extraDisabledReason || ""
        root.extraUnlimited = cache.extraUnlimited || false
        root.planName = cache.plan || ""
        root.sessionReset = cache.sessionReset || ""
        root.weeklyReset = cache.weeklyReset || ""
        root.sessionResetTime = cache.sessionResetTs ? new Date(cache.sessionResetTs) : null
        root.weeklyResetTime = cache.weeklyResetTs ? new Date(cache.weeklyResetTs) : null
        root.lastSuccessTime = timestamp
        root.lastUpdate = Qt.formatTime(new Date(timestamp), "hh:mm:ss") + " *"
        root.isStale = age > root.staleThresholdMs
        console.log("Claude Usage: Loaded cache, age:", Math.round(age/60000), "min, stale:", root.isStale)
    }

    function loadCache() {
        if (root.cacheStore) {
            var json = root.cacheStore.read(root.cacheKey)
            if (json.length > 10) {
                try {
                    var cache = JSON.parse(json)
                    applyCache(cache, cache.timestamp)
                    dropConfigCache()
                    return
                } catch (e) {
                    console.log("Claude Usage: Cache parse error:", e)
                }
            }
        }
        // No LocalStorage row yet: the config entry of 2.5.2, else the old file
        var stored = Plasmoid.configuration.usageCache || ""
        if (stored.length > 10) {
            try {
                applyCache(JSON.parse(stored), Number(Plasmoid.configuration.usageCacheTime) || 0)
                root.lastSavedCache = stored
                return
            } catch (e) {
                console.log("Claude Usage: Cache parse error:", e)
            }
        }
        cacheReader.connectSource("cat " + root.cacheFileExpr + " 2>/dev/null")
    }

    // Reads the cache file of earlier versions (once, until the first save)
    Plasma5Support.DataSource {
        id: cacheReader
        engine: "executable"
        connectedSources: []

        onNewData: function(sourceName, data) {
            var stdout = (data["stdout"] || "").trim()
            disconnectSource(sourceName)
            if (stdout.length > 10) {
                try {
                    var cache = JSON.parse(stdout)
                    applyCache(cache, cache.timestamp)
                } catch (e) {
                    console.log("Claude Usage: Cache parse error:", e)
                }
            }
        }
    }

    function saveCache() {
        var cache = {
            session: root.sessionUsagePercent,
            weekly: root.weeklyUsagePercent,
            sonnet: root.sonnetWeeklyPercent,
            opus: root.opusWeeklyPercent,
            hasSonnet: root.hasSonnetData,
            hasOpus: root.hasOpusData,
            modelLimits: root.modelLimits,
            plan: root.planName,
            sessionReset: root.sessionReset,
            weeklyReset: root.weeklyReset,
            sessionResetTs: root.sessionResetTime ? root.sessionResetTime.getTime() : null,
            weeklyResetTs: root.weeklyResetTime ? root.weeklyResetTime.getTime() : null,
            models: root.modelUsage,
            sessionActive: root.sessionActive,
            sessionIdle: root.sessionIdle,
            weeklyActive: root.weeklyActive,
            sessionSeverity: root.sessionSeverity,
            weeklySeverity: root.weeklySeverity,
            samples: root.usageSamples,
            extraEnabled: root.extraEnabled,
            extraUsed: root.extraUsedCents,
            extraLimit: root.extraLimitCents,
            extraCurrency: root.extraCurrency,
            extraDecimals: root.extraDecimals,
            extraDisabledReason: root.extraDisabledReason,
            extraUnlimited: root.extraUnlimited
        }
        // Model names for the settings page
        // Rows that are only a kind (e.g. "Team weekly") are no model
        var known = (root.modelLimits || []).filter(function(m) { return m.scope !== "" })
            .map(function(m) { return m.label || "" })
            .filter(function(n) { return n !== "" }).join(",")
        if (known !== "" && known !== Plasmoid.configuration.knownModels)
            Plasmoid.configuration.knownModels = known

        if (root.cacheStore) {
            // The age decides whether the cached values are shown after a restart.
            cache.timestamp = Date.now()
            if (root.cacheStore.write(root.cacheKey, JSON.stringify(cache))) {
                dropConfigCache()
                return
            }
        }
        // Without LocalStorage: the config entry, written only when the data
        // changes, its timestamp separately
        var json = JSON.stringify(cache)
        if (json !== root.lastSavedCache) {
            Plasmoid.configuration.usageCache = json
            root.lastSavedCache = json
        }
        Plasmoid.configuration.usageCacheTime = String(Date.now())
    }

    // Stale checker
    Timer {
        id: staleTimer
        interval: 60000
        running: true
        repeat: true
        onTriggered: {
            if (root.lastSuccessTime > 0) {
                root.isStale = (Date.now() - root.lastSuccessTime) > root.staleThresholdMs
            }
        }
    }

    // Auth watcher
    // Polled only while signed out: `claude auth status --json` through the
    // runner (0.05 s, local), so signing in brings the usage back by itself.
    // A persistent source re-run by the engine, so plasma5support does not
    // add and remove one every minute.
    Plasma5Support.DataSource {
        id: authWatcher
        engine: "executable"
        interval: 60000
        connectedSources: root.signedOut && !root.baseUrl && !root.claudeCliMissing ? [root.usageAuthCmd] : []

        onNewData: function(sourceName, data) {
            var run = UsageParse.parseRunnerOutput(data["stdout"] || "")
            if (run.auth && run.auth.rc === 0 && run.auth.data && run.auth.data.loggedIn) {
                console.log("Claude Usage: Claude Code sign-in detected, reloading")
                // Clearing signedOut disconnects this source, and
                // plasma5support deletes the relay that is delivering this
                // data. The relay writes to itself once this handler
                // returns, so the reset waits until then (#32).
                Qt.callLater(function() {
                    root.markSignedIn()
                    root.refresh()
                })
            }
        }
    }

    // Process checker: is a Claude Code process (not the widget's own) running?
    // Drives the visibility setting and the idle rate (usageIntervalMs), so it
    // runs in every visibility mode, as one persistent source.
    // The widget's own `claude -p /usage` and `claude auth status` runs are
    // filtered out by their arguments, and the result is ignored while a run
    // is in flight and for 10 s after it, so they never count as "Claude is
    // running" (the hide modes would flicker and every run start another).
    readonly property int ownRunGraceMs: 10000
    // Any Claude Code process, whatever the visibility setting. Assumed
    // running until the first check.
    property bool claudeProcessRunning: true

    Plasma5Support.DataSource {
        id: processChecker
        engine: "executable"
        interval: Math.max(Plasmoid.configuration.processCheckInterval || 30, 5) * 1000
        connectedSources: ["pgrep -ax claude 2>/dev/null | grep -v -e ' -p /usage --output-format stream-json' -e ' auth status --json'"]

        onNewData: function(sourceName, data) {
            var stdout = data["stdout"] || ""

            if (root.usageRunInFlight || Date.now() - root.usageRunEndedAt < root.ownRunGraceMs) return

            var running = stdout.trim().length > 0
            var wasRunning = root.claudeProcessRunning
            root.claudeProcessRunning = running

            var vis = Plasmoid.configuration.processVisibility || "always"
            if (vis !== "always") {
                root.claudeRunning = running
                if (vis === "fully_hidden") {
                    Plasmoid.status = running
                        ? PlasmaCore.Types.ActiveStatus
                        : PlasmaCore.Types.HiddenStatus
                }
            }

            // Back from the idle rate: fetch now
            if (running && !wasRunning) {
                loadUsage(false)
            }
        }
    }

    // processChecker runs as soon as its source is connected and corrects the
    // status from there; until then the last known state is used.
    function updateProcessVisibility() {
        var vis = Plasmoid.configuration.processVisibility || "always"
        if (vis === "always") {
            root.claudeRunning = true
            Plasmoid.status = PlasmaCore.Types.ActiveStatus
        } else if (vis === "hide_usage") {
            Plasmoid.status = PlasmaCore.Types.ActiveStatus
        } else {
            Plasmoid.status = root.claudeRunning ? PlasmaCore.Types.ActiveStatus : PlasmaCore.Types.HiddenStatus
        }
    }

    Connections {
        target: Plasmoid.configuration
        function onProcessVisibilityChanged() {
            updateProcessVisibility()
        }
    }

    Connections {
        target: Plasmoid.configuration
        function onCredentialsPathChanged() {
            // A run already in flight carries the old folder in its source
            // name, so drop it before it can land on top of the new account.
            usageRunner.connectedSources = []
            root.usageRunInFlight = false
            usageRunWatchdog.stop()
            modelUsageReader.connectedSources = []
            root.activeModelScanCmd = ""

            root.accountEmail = ""
            root.wasSignedIn = false
            root.usageUnsafe = false
            root.alertedThresholds = ({})
            root.planName = ""
            root.sessionUsagePercent = 0
            root.weeklyUsagePercent = 0
            root.modelUsage = []
            root.modelLimits = []
            root.sessionActive = false
            root.sessionIdle = false
            root.weeklyActive = false
            root.sessionSeverity = ""
            root.weeklySeverity = ""
            root.usageSamples = []
            root.tokenStats = []
            root.extraEnabled = false
            root.extraUnlimited = false
            root.extraUsedCents = 0
            root.extraLimitCents = 0
            root.extraCurrency = "USD"
            root.extraDecimals = 2
            root.extraDisabledReason = ""
            root.modelTokenBuckets = []
            root.modelTokens = []
            // An instance with its own account keeps its own row; whatever it
            // holds belongs to the previous account.
            dropConfigCache()
            root.lastSavedCache = ""
            if (root.cacheStore && root.configuredClaudePath) root.cacheStore.remove(root.cacheKey)
            loadCache()

            refresh()
            refreshTokenStats()
        }
    }

    // --- Claude config location ------------------------------------------
    // The "Claude config folder" setting (credentialsPath, its name from
    // when it pointed at the credentials file). Empty keeps Claude Code's
    // own choice, $CLAUDE_CONFIG_DIR included. A path to a file (an old
    // ".../.credentials.json" value) stands for its folder. The widget never
    // reads Claude Code's sign-in files: the folder is only handed to the
    // claude processes it runs and used for the token stats.
    readonly property string configuredClaudePath: (Plasmoid.configuration.credentialsPath || "").trim()
        .replace(/\/*\.credentials\.json$/, "").replace(/(.)\/+$/, "$1")

    // Shell-quotes a user-supplied path. A leading ~ is expanded here because
    // single quotes would otherwise hand it to cat literally.
    function shQuotePath(p) {
        var quoted = function(s) { return "'" + String(s).replace(/'/g, "'\\''") + "'" }
        if (p === "~") return "\"$HOME\""
        if (p.indexOf("~/") === 0) return "\"$HOME\"" + quoted(p.substring(1))
        return quoted(p)
    }

    // The "Proxy" setting, for the widget's own requests (usage, service
    // status, update checks). The command text only changes with the
    // setting, so it stays a constant executable source. Claude Code only
    // takes an http(s) proxy (HTTPS_PROXY), so a SOCKS proxy applies to the
    // curl requests only.
    readonly property string proxyUrl: (Plasmoid.configuration.proxyUrl || "").trim()
    readonly property bool proxyIsHttp: /^https?:\/\//i.test(root.proxyUrl)

    function shQuote(s) {
        return "'" + String(s).replace(/'/g, "'\\''") + "'"
    }

    function curlProxyArg() {
        return root.proxyUrl ? " --proxy " + shQuote(root.proxyUrl) : ""
    }

    function claudeDirExpr() {
        var p = root.configuredClaudePath
        if (!p) return "\"${CLAUDE_CONFIG_DIR:-$HOME/.claude}\""
        if (/\.json$/i.test(p)) {
            var cut = p.lastIndexOf("/")
            return shQuotePath(cut > 0 ? p.substring(0, cut) : (cut === 0 ? "/" : "."))
        }
        return shQuotePath(p.replace(/\/+$/, ""))
    }

    // Assignment prefix so child processes (claude, find) see the same folder.
    // Only emitted when configured, so the default command stays byte-identical.
    function claudeDirEnvPrefix() {
        return root.configuredClaudePath
            ? "env CLAUDE_CONFIG_DIR=" + claudeDirExpr() + " " : ""
    }

    // The usage runner's commands. Each is a constant string per setting
    // (folder, proxy): poll, force, auth and which per configuration, as
    // every distinct executable command stays in plasmashell's memory.
    readonly property string usageScriptPath: Qt.resolvedUrl("../scripts/usage_report.sh").toString().replace("file://", "")
    readonly property string usageCmdPrefix: claudeDirEnvPrefix()
        + (root.proxyIsHttp ? "env HTTPS_PROXY=" + shQuote(root.proxyUrl) + " HTTP_PROXY=" + shQuote(root.proxyUrl) + " " : "")
        + "sh " + shQuote(root.usageScriptPath)
    readonly property string usagePollCmd: root.usageCmdPrefix + " poll"
    readonly property string usageForceCmd: root.usageCmdPrefix + " force"
    readonly property string usageAuthCmd: root.usageCmdPrefix + " auth"
    readonly property string usageWhichCmd: root.usageCmdPrefix + " which"
    readonly property string tokenScanScriptPath: Qt.resolvedUrl("../scripts/scan_tokens.sh").toString().replace("file://", "")
    readonly property string tokenScanCmd: claudeDirEnvPrefix() + "sh " + shQuote(root.tokenScanScriptPath)

    // Every instance pointed at its own account keeps its own cache, so usage,
    // plan and trend history never leak between accounts. The default instance
    // keeps the original file.
    readonly property string cacheFileExpr: root.configuredClaudePath
        ? "\"$HOME/.local/share/claude-usage-cache-" + Plasmoid.id + ".json\""
        : "$HOME/.local/share/claude-usage-cache.json"

    // Usage runner -- usage_report.sh asks Claude Code itself (`claude -p
    // "/usage"`) and prints the line protocol usageparse.js reads. One-shot:
    // its own DataSource with interval 0, connected per run and dropped in
    // onNewData, never bound to state (#32). usageRunInFlight keeps it to one
    // run at a time; the watchdog clears it should a run never report back
    // (the script gives up after about 2.5 minutes).
    Plasma5Support.DataSource {
        id: usageRunner
        engine: "executable"
        interval: 0
        connectedSources: []

        onNewData: function(sourceName, data) {
            disconnectSource(sourceName)
            root.usageRunInFlight = false
            root.usageRunEndedAt = Date.now()
            usageRunWatchdog.stop()
            root.handleUsageRun(data["stdout"] || "", data["exit code"])
        }
    }

    Timer {
        id: usageRunWatchdog
        // Longer than the script can take (its own timeouts add up to about
        // 170 s), so a run is never given up on while it still works; the
        // flock makes a run started after this wait for the old one.
        interval: 240000
        repeat: false
        onTriggered: {
            console.log("Claude Usage: usage run did not report back, allowing a new one")
            usageRunner.connectedSources = []
            root.usageRunInFlight = false
            root.usageRunEndedAt = Date.now()
            root.isLoading = false
        }
    }

    // Version detection
    property string claudeVersion: ""

    Plasma5Support.DataSource {
        id: versionReader
        engine: "executable"
        connectedSources: []

        onNewData: function(sourceName, data) {
            var stdout = (data["stdout"] || "").trim()
            disconnectSource(sourceName)
            var match = stdout.match(/^(\d+\.\d+\.\d+)/)
            if (match) {
                root.claudeVersion = match[1]
                console.log("Claude Usage: Detected version:", root.claudeVersion)
                refreshInstallations()
            }
        }
    }

    // Update check timer
    Timer {
        id: updateCheckTimer
        interval: 21600000
        running: Plasmoid.configuration.enableUpdateCheck !== false
        repeat: true
        onTriggered: checkForUpdate()
        onRunningChanged: if (running) checkForUpdate()
    }

    // Token stats reader (pure QML, no python)
    Plasma5Support.DataSource {
        id: tokenStatsReader
        engine: "executable"
        connectedSources: []

        onNewData: function(sourceName, data) {
            var stdout = (data["stdout"] || "").trim()
            disconnectSource(sourceName)
            if (stdout.length < 2) return
            try {
                root.tokenStats = parseTokenStatsOutput(stdout)
            } catch (e) {
                console.log("Claude Usage: token stats parse error:", e)
            }
        }
    }

    function parseTokenStatsOutput(raw) {
        var lines = raw.split("\n")
        var models = {}
        for (var i = 0; i < lines.length; i++) {
            var parts = lines[i].split("|")
            if (parts.length < 5) continue
            var model = parts[0]
            if (!models[model]) models[model] = { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 }
            models[model].input += parseInt(parts[1]) || 0
            models[model].output += parseInt(parts[2]) || 0
            models[model].cacheRead += parseInt(parts[3]) || 0
            models[model].cacheWrite += parseInt(parts[4]) || 0
        }
        var stats = []
        for (var m in models) {
            var u = models[m]
            stats.push({
                model: m,
                name: prettyModelName(m),
                total: u.input + u.output + u.cacheRead + u.cacheWrite,
                output: u.output
            })
        }
        return sortModels(stats, "model")
    }

    Timer {
        id: tokenStatsTimer
        interval: 900000
        running: true
        repeat: true
        onTriggered: refreshTokenStats()
    }

    Timer {
        id: clockTimer
        interval: 30000
        running: true
        repeat: true
        onTriggered: root.nowTick = Date.now()
    }

    // Installations reader
    Plasma5Support.DataSource {
        id: installsReader
        engine: "executable"
        connectedSources: []

        onNewData: function(sourceName, data) {
            var stdout = (data["stdout"] || "").trim()
            disconnectSource(sourceName)
            var found = []
            if (root.claudeVersion !== "") {
                found.push({ name: "CLI", version: root.claudeVersion })
            }
            if (stdout.length > 0) {
                var lines = stdout.split("\n")
                for (var i = 0; i < lines.length; i++) {
                    var parts = lines[i].split("|")
                    if (parts.length === 2 && parts[1]) {
                        found.push({ name: parts[0], version: parts[1] })
                    }
                }
            }
            root.installations = found
        }
    }

    function refreshInstallations() {
        installsReader.connectSource("bash -c 'for p in \"VS Code:.vscode\" \"Cursor:.cursor\" \"Windsurf:.windsurf\"; do n=\"${p%%:*}\"; d=\"$HOME/${p#*:}/extensions\"; v=$(ls -d \"$d\"/anthropic.claude-code-* 2>/dev/null | sed -e \"s/.*claude-code-//\" -e \"s/-[a-z].*//\" | sort -V | tail -n1); [ -n \"$v\" ] && printf \"%s|%s\\n\" \"$n\" \"$v\"; done; true'")
    }

    // Desktop notifications
    Plasma5Support.DataSource {
        id: notifier
        engine: "executable"
        connectedSources: []
        onNewData: function(sourceName, data) { disconnectSource(sourceName) }
    }

    function sendNotification(title, body) {
        if (Plasmoid.configuration.enableNotifications === false) return
        var esc = function(s) { return String(s).replace(/'/g, "'\\''") }
        notifier.connectSource("notify-send -a 'Claude Usage' -i claude-usage-widget '" + esc(title) + "' '" + esc(body) + "'")
    }

    function refreshTokenStats() {
        // Log timestamps are UTC, so "today" is the UTC date too.
        var today = new Date().toISOString().substring(0, 10)
        var script = "bash -c 'find \"${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects\" -name \"*.jsonl\" -mtime -2 -printf \"%T@ %p\\n\" 2>/dev/null | sort -rn | head -50 | cut -d\" \" -f2- | while read f; do grep -F '\\''\"timestamp\":\"" + today + "'\\'' \"$f\" 2>/dev/null | grep -o '\\''\"model\":\"[^\"]*\".*\"input_tokens\":[0-9]*.*\"output_tokens\":[0-9]*'\\''; done | sed -E '\\''s/.*\"model\":\"([^\"]*)\".*\"input_tokens\":([0-9]+).*\"output_tokens\":([0-9]+).*/\\1|\\2|\\3|0|0/'\\'' 2>/dev/null; true'"
        tokenStatsReader.connectSource(claudeDirEnvPrefix() + script)
        scanModelUsage()
    }

    // Aggregates per-model token usage from local Claude Code transcripts
    // via scan_tokens.sh (hourly buckets over the last 8 days, constant command).
    // Machine-local CLI usage only; does not include claude.ai web/desktop.
    Plasma5Support.DataSource {
        id: modelUsageReader
        engine: "executable"
        connectedSources: []

        onNewData: function(sourceName, data) {
            var stdout = (data["stdout"] || "").trim()
            disconnectSource(sourceName)
            if (sourceName !== root.activeModelScanCmd) return
            var buckets = []
            if (stdout.length > 0) {
                var lines = stdout.split("\n")
                for (var i = 0; i < lines.length; i++) {
                    var parts = lines[i].split("\t")
                    if (parts.length !== 3) continue
                    var tokens = parseInt(parts[2], 10)
                    if (!isNaN(tokens) && tokens > 0)
                        buckets.push({ hour: parts[0], model: parts[1], tokens: tokens })
                }
            }
            root.modelTokenBuckets = buckets
            rebuildModelTokens()
        }
    }

    function scanModelUsage() {
        if (!root.showTokenPie) return
        var cmd = root.tokenScanCmd
        root.activeModelScanCmd = cmd
        modelUsageReader.connectSource(cmd)
    }

    function rebuildModelTokens() {
        if (!root.weeklyResetTime || root.modelTokenBuckets.length === 0) {
            root.modelTokens = []
            return
        }
        var startHour = new Date(root.weeklyResetTime.getTime() - 7 * 86400000).toISOString().substring(0, 13)
        var byName = {}, sum = 0
        for (var i = 0; i < root.modelTokenBuckets.length; i++) {
            var b = root.modelTokenBuckets[i]
            if (b.hour < startHour) continue
            var name = prettyModelName(b.model)
            byName[name] = (byName[name] || 0) + b.tokens
            sum += b.tokens
        }
        if (sum <= 0) {
            root.modelTokens = []
            return
        }
        var arr = []
        for (var k in byName) arr.push({ name: k, tokens: byName[k], share: byName[k] / sum * 100 })
        arr.sort(function(a, b) { return b.tokens - a.tokens })
        root.modelTokens = arr
    }

    // Terminal launcher
    Plasma5Support.DataSource {
        id: claudeLauncher
        engine: "executable"
        connectedSources: []

        onNewData: function(sourceName, data) {
            disconnectSource(sourceName)
            console.log("Claude Usage: Terminal launched")
        }
    }

    // These terminals run everything after -e as the command; any other
    // TerminalApplication goes to the chain below.
    function launchInTerminal(cmd) {
        claudeLauncher.connectSource(claudeDirEnvPrefix() + "bash -c 'cd $HOME && "
            + "t=$(kreadconfig6 --file kdeglobals --group General --key TerminalApplication 2>/dev/null); "
            + "case \"${t%% *}\" in kitty|alacritty|ghostty|foot|wezterm|xterm) ;; *) t= ;; esac; "
            + "if [ -n \"$t\" ] && command -v \"${t%% *}\" >/dev/null; then $t -e env -u CLAUDECODE bash -lc \"" + cmd + "; exec ${SHELL:-bash}\"; "
            + "elif command -v konsole >/dev/null; then konsole --hold -e env -u CLAUDECODE bash -lc \"" + cmd + "\"; elif command -v gnome-terminal >/dev/null; then gnome-terminal -- env -u CLAUDECODE bash -lc \"" + cmd + "; exec bash\"; elif command -v xfce4-terminal >/dev/null; then xfce4-terminal --hold -e \"env -u CLAUDECODE bash -lc \\\"" + cmd + "\\\"\"; elif command -v xterm >/dev/null; then xterm -hold -e env -u CLAUDECODE bash -lc \"" + cmd + "\"; fi &'")
    }

    // Usage comes from Claude Code (usage_report.sh), or from a custom
    // endpoint with an API key.
    function loadUsage(force) {
        root.isLoading = true
        var configBaseUrl = (Plasmoid.configuration.baseUrl || "").trim()
        // While signed out the message stays until a sign-in turns up, instead
        // of blinking at every poll.
        if (configBaseUrl || !root.signedOut) root.errorMsg = ""
        if (configBaseUrl) {
            markSignedIn()
            root.baseUrl = configBaseUrl.replace(/\/$/, "")
            root.apiKey = (Plasmoid.configuration.apiKey || "").trim()
            root.planName = "API Key"
            console.log("Claude Usage: Using configured base URL:", root.baseUrl)
            if (root.apiKey) {
                fetchUsageFromApi(force)
            } else {
                root.errorMsg = "API key not configured"
                root.isLoading = false
            }
        } else {
            root.baseUrl = ""
            root.apiKey = ""
            runUsageReport(force)
        }
    }

    // Counts the next poll from this one. Otherwise a tick within
    // minFetchIntervalMs of a manual refresh is skipped and the data waits a
    // whole extra interval (30 minutes while Claude Code is not running). Not
    // started here when it is stopped: rate limits and usageUnsafe keep it off.
    function restartPollInterval() {
        if (refreshTimer.running) refreshTimer.restart()
    }

    function runUsageReport(force) {
        if (root.usageRunInFlight) {
            console.log("Claude Usage: usage run already in flight, skipping")
            return
        }
        if (root.usageUnsafe && !force) {
            root.isLoading = false
            return
        }
        var now = Date.now()
        if (!force && root.lastFetchTime > 0 && (now - root.lastFetchTime) < root.minFetchIntervalMs) {
            console.log("Claude Usage: Skipping fetch, too soon since last request")
            root.isLoading = false
            return
        }
        root.lastFetchTime = now
        root.usageRunInFlight = true
        restartPollInterval()
        usageRunWatchdog.restart()
        if (root.proxyUrl && !root.proxyIsHttp && !root.socksProxyNoted) {
            root.socksProxyNoted = true
            console.log("Claude Usage: Claude Code takes only an http(s) proxy; the proxy setting is not used for the usage")
        }
        usageRunner.connectSource(force ? root.usageForceCmd : root.usagePollCmd)
    }
    property bool socksProxyNoted: false

    // One usage_report.sh run: states from usageparse.interpretRun()
    function handleUsageRun(stdout, exitCode) {
        root.isLoading = false
        var run = UsageParse.parseRunnerOutput(stdout)
        var r = UsageParse.interpretRun(run, Date.now())
        if (run.hooks > 0) console.log("Claude Usage: hook events ran during the usage run:", run.hooks)

        if (r.account && r.account.loggedIn) {
            root.accountEmail = r.account.email
            if (r.account.plan !== "") root.planName = r.account.plan
        }
        if (r.state !== "nocli" && root.claudeCliMissing)
            Qt.callLater(function() { root.claudeCliMissing = false })

        switch (r.state) {
        case "ok":
            markSignedIn()
            root.usageUnsafe = false
            applyUsage(r.usage)
            console.log("Claude Usage: usage report" + (r.cached ? " (shared, " + run.status.age + " s old)" : "")
                + " - session:", root.sessionIdle ? "not started" : root.sessionUsagePercent, "weekly:", root.weeklyUsagePercent)
            break
        case "nocli":
            console.log("Claude Usage: Claude Code not found")
            // Feeds cliChecker's sources, which this handler does not belong to;
            // still after the delivery, like everywhere else.
            Qt.callLater(function() {
                root.cliChecked = true
                root.claudeCliMissing = true
            })
            markSignedOut("", false)
            break
        case "signedout":
            if (!root.signedOut) console.log("Claude Usage: Claude Code is not signed in" + (r.reason ? " (" + r.reason + ")" : ""))
            // Tell the user once, when a sign-in that worked ends
            markSignedOut(r.reason, root.wasSignedIn)
            break
        case "busy":
            console.log("Claude Usage: another widget's usage run took too long, trying again later")
            root.lastFetchTime = 0
            break
        case "unsafe":
            console.log("Claude Usage: STOPPED polling, the /usage run was not free:", r.reason)
            root.usageUnsafe = true
            markSignedIn()
            setUsageError(i18n.tr("Claude Code's /usage output changed. Update the widget."))
            break
        case "tooold":
            console.log("Claude Usage: Claude Code gave no usage report:", r.reason)
            markSignedIn()
            setUsageError(i18n.tr("Claude Code is too old to report usage. Run claude update."))
            break
        case "notsubscription":
            console.log("Claude Usage: Claude Code is not signed in with a Claude subscription:", r.account ? r.account.authMethod : "")
            markSignedIn()
            setUsageError(i18n.tr("Usage needs a Claude subscription sign-in in Claude Code"))
            break
        case "tokenerror":
            console.log("Claude Usage: Claude Code could not fetch the usage (" + (r.reason || "authentication") + "), re-login needed")
            markSignedIn()
            root.hasTokenError = true
            root.hasRateLimitError = false
            root.hasNetworkError = false
            root.errorMsg = ""
            break
        case "ratelimited":
            markSignedIn()
            root.hasNetworkError = false
            root.rateLimitRetryMs = 0
            root.rateLimitRetryCount++
            console.log("Claude Usage: usage rate limited (retry #" + root.rateLimitRetryCount + ", waiting: " + root.rateLimitBackoffMs / 1000 + "s)")
            root.hasRateLimitError = true
            root.lastFetchTime = 0
            root.errorMsg = ""
            break
        default: // network, unavailable
            console.log("Claude Usage: no usage this time (" + r.state + (r.reason ? ", " + r.reason : "")
                + ", exit " + r.exit + "), keeping cached data")
            if (r.account && r.account.loggedIn) markSignedIn()
            root.hasNetworkError = true
            root.errorMsg = ""
            root.lastFetchTime = 0
            break
        }
    }

    // An error that replaces the metrics (errorMsg), other states cleared
    function setUsageError(msg) {
        root.hasTokenError = false
        root.hasRateLimitError = false
        root.hasNetworkError = false
        root.errorMsg = msg
    }

    // Custom endpoint: the old usage API shape, fetched with the API key
    function fetchUsageFromApi(force) {
        var now = Date.now()
        if (!force && root.lastFetchTime > 0 && (now - root.lastFetchTime) < root.minFetchIntervalMs) {
            console.log("Claude Usage: Skipping fetch, too soon since last request")
            root.isLoading = false
            return
        }
        root.lastFetchTime = now
        restartPollInterval()

        var url = root.baseUrl + "/api/oauth/usage"
        var xhr = new XMLHttpRequest()
        xhr.open("GET", url)
        xhr.setRequestHeader("Content-Type", "application/json")
        xhr.setRequestHeader("anthropic-beta", "oauth-2025-04-20")
        xhr.setRequestHeader("x-api-key", root.apiKey)

        xhr.onreadystatechange = function() {
            if (xhr.readyState === XMLHttpRequest.DONE) {
                var retryAfter = parseInt(xhr.getResponseHeader("retry-after") || "0")
                handleUsageResponse(xhr.status, xhr.responseText, retryAfter)
            }
        }

        xhr.send()
    }

    // The normalised usage (usageparse.js) of either source
    function applyUsage(u) {
        root.sessionUsagePercent = u.session
        root.weeklyUsagePercent = u.weekly
        root.sessionIdle = !u.sessionKnown
        root.sessionActive = u.sessionActive
        root.weeklyActive = u.weeklyActive
        root.sessionSeverity = u.sessionSeverity
        root.weeklySeverity = u.weeklySeverity
        root.modelLimits = u.modelLimits
        root.modelUsage = sortModels(u.modelUsage.map(function(m) {
            return { key: m.key, name: modelDisplayName(m.key), percent: m.percent }
        }), "key")
        root.hasSonnetData = u.hasSonnet
        root.hasOpusData = u.hasOpus
        root.sonnetWeeklyPercent = u.sonnet
        root.opusWeeklyPercent = u.opus

        // Extra usage (paid overage budget)
        root.extraEnabled = u.extra.enabled
        root.extraUnlimited = u.extra.unlimited
        root.extraUsedCents = u.extra.usedCents
        root.extraLimitCents = u.extra.limitCents
        root.extraCurrency = u.extra.currency
        root.extraDecimals = u.extra.decimals
        root.extraDisabledReason = u.extra.disabledReason

        // A missing window has no reset: no countdown and no time marker
        if (u.sessionResetsAt > 0) {
            root.sessionResetTime = new Date(u.sessionResetsAt)
            root.sessionReset = Qt.formatTime(root.sessionResetTime, "hh:mm")
        } else if (!u.sessionKnown) {
            root.sessionResetTime = null
            root.sessionReset = ""
        }
        if (u.weeklyResetsAt > 0) {
            root.weeklyResetTime = new Date(u.weeklyResetsAt)
            root.weeklyReset = Qt.formatDateTime(root.weeklyResetTime, "MMM d, hh:mm")
        } else if (!u.weeklyKnown) {
            // No weekly row (e.g. limits: []): no stale reset from before
            root.weeklyResetTime = null
            root.weeklyReset = ""
        }

        root.lastUpdate = Qt.formatTime(new Date(), "hh:mm:ss")
        root.lastSuccessTime = Date.now()
        root.isStale = false
        root.errorMsg = ""
        root.hasTokenError = false
        root.hasRateLimitError = false
        root.hasNetworkError = false
        root.rateLimitRetryCount = 0
        root.rateLimitRetryMs = 0

        // Trend history
        var samples = root.usageSamples.slice()
        var nowTs = Date.now()
        if (samples.length === 0 || nowTs - samples[samples.length - 1].t >= 900000) {
            samples.push({ t: nowTs, session: root.sessionUsagePercent, weekly: root.weeklyUsagePercent })
        }
        root.usageSamples = samples.filter(function(s) { return nowTs - s.t < 604800000 })

        root.nowTick = Date.now()
        checkAlerts()
        saveCache()
    }

    function handleUsageResponse(status, responseText, retryAfterSec) {
        root.isLoading = false

        if (status === 200) {
            try {
                applyUsage(UsageParse.parseOauthUsage(JSON.parse(responseText)))
                console.log("Claude Usage: API success - session:", root.sessionUsagePercent, "weekly:", root.weeklyUsagePercent)
            } catch (e) {
                console.log("Claude Usage: JSON parse error:", e)
                root.errorMsg = "Parse error"
            }
        } else if (status === 401) {
            root.hasNetworkError = false
            root.errorMsg = i18n.tr("Invalid API key")
            console.log("Claude Usage: 401 Unauthorized - invalid API key")
        } else if (status === 403) {
            root.hasNetworkError = false
            console.log("Claude Usage: 403 Permission error")
            root.hasTokenError = true
            root.hasRateLimitError = false
            root.rateLimitRetryCount = 0
            root.errorMsg = ""
        } else if (status === 404) {
            root.hasNetworkError = false
            root.errorMsg = i18n.tr("Endpoint not found")
            console.log("Claude Usage: 404 Not Found")
        } else if (status === 429) {
            root.hasNetworkError = false
            if (retryAfterSec > 0) {
                root.rateLimitRetryMs = retryAfterSec * 1000
            }
            root.rateLimitRetryCount++
            console.log("Claude Usage: 429 Rate limited (retry #" + root.rateLimitRetryCount + ", retry-after: " + retryAfterSec + "s, waiting: " + root.rateLimitBackoffMs/1000 + "s)")
            root.hasRateLimitError = true
            root.lastFetchTime = 0
            root.errorMsg = ""
        } else if (status === 0) {
            console.log("Claude Usage: Network error, keeping cached data")
            root.hasNetworkError = true
            root.errorMsg = ""
            root.lastFetchTime = 0
        } else {
            root.errorMsg = i18n.tr("API error") + " (" + status + ")"
            console.log("Claude Usage: API error:", status)
        }
    }

    // The Refresh button: a fresh run, also after the fail-safe stopped polling
    function refresh() {
        root.hasTokenError = false
        root.hasRateLimitError = false
        root.hasNetworkError = false
        root.rateLimitRetryCount = 0
        root.rateLimitRetryMs = 0
        root.lastFetchTime = 0
        loadUsage(true)
    }

    // Compact representation (panel)
    readonly property bool isVerticalLayout: Plasmoid.configuration.panelLayout === "vertical"
    readonly property string effectivePanelStyle: {
        var s = Plasmoid.configuration.panelStyle || "ring"
        return s === "circular" ? "ring" : s
    }
    readonly property bool useTimeAware: Plasmoid.configuration.useTimeAwareColors !== false

    // Metrics scale as a fraction. 100% leaves every size exactly as it was;
    // both representations derive their sizes from this single value.
    readonly property real metricsScale: Math.max(100, Math.min(Plasmoid.configuration.metricsScale || 100, 300)) / 100
    readonly property int classicBarHeight: Math.round(10 * metricsScale)

    // Hidden through opacity and enabled, not visible: libplasma sets the
    // representations visible from C++ (e.g. after a resize), which would
    // override a visible binding until desktopHidden changes again.
    compactRepresentation: CompactView {
        opacity: root.desktopHidden ? 0 : 1
        enabled: !root.desktopHidden
    }

    // Full representation (popup) - switchable between classic and card
    readonly property bool useCardPopup: (Plasmoid.configuration.popupStyle || "card") === "card"

    fullRepresentation: Item {
        id: fullRepItem
        opacity: root.desktopHidden ? 0 : 1
        enabled: !root.desktopHidden

        readonly property bool classicScrollable: Plasmoid.configuration.scrollableContent === true

        property var classicCardOrder: []

        function parseClassicCardOrder() {
            try {
                classicCardOrder = JSON.parse(Plasmoid.configuration.cardOrder || "[]")
            } catch (e) {
                classicCardOrder = []
            }
            if (classicCardOrder.length === 0) {
                classicCardOrder = [
                    {id: "usage", enabled: true},
                    {id: "models", enabled: true},
                    {id: "extra", enabled: true},
                    {id: "tokens", enabled: true},
                    {id: "trend", enabled: true},
                    {id: "installations", enabled: true},
                    {id: "links", enabled: true}
                ]
            }
        }

        Component.onCompleted: parseClassicCardOrder()
        Connections {
            target: Plasmoid.configuration
            function onCardOrderChanged() { fullRepItem.parseClassicCardOrder() }
        }

        property var classicCardComponents: ({
            "usage": classicUsageComp,
            "models": classicModelsComp,
            "extra": classicExtraComp,
            "tokens": classicTokensComp,
            "trend": classicTrendComp,
            "installations": classicInstallationsComp,
            "links": classicLinksComp
        })

        function classicCardVisible(id) {
            if (id === "extra") return root.extraVisible
            if (id === "tokens") return root.tokenStats.length > 0 || root.modelTokens.length > 0
            if (id === "trend") return root.usageSamples.length >= 2
            if (id === "installations") return root.installations.length > 0
            if (id === "links") return root.parsedQuickLinks.length > 0
            return true
        }

        property real targetWidth: root.useCardPopup
            ? (cardLoader.item ? cardLoader.item.Layout.preferredWidth : Kirigami.Units.gridUnit * 17)
            : Kirigami.Units.gridUnit * 16
        property real targetHeight: root.useCardPopup
            ? (cardLoader.item ? cardLoader.item.Layout.preferredHeight : Kirigami.Units.gridUnit * 20)
            : classicColumn.implicitHeight + Kirigami.Units.largeSpacing * 2

        // Right after a style switch, pin the minimum to the target as well
        // as the maximum below. An existing popup is restored at its
        // remembered size constrained into [minimum, maximum]; preferredWidth
        // applies only when the popup is first created. After a style switch
        // the remembered size belongs to the other style, so lowering the
        // maximum alone can shrink the popup but can never grow it, and it
        // settles on the minimum instead of the target. Collapsing the range
        // to a single value for the duration leaves no room to settle short.
        Layout.minimumWidth: styleSwitchPin.running ? targetWidth : (root.useCardPopup
            ? (cardLoader.item ? cardLoader.item.Layout.minimumWidth : Kirigami.Units.gridUnit * 16)
            : Kirigami.Units.gridUnit * 14)
        Layout.minimumHeight: styleSwitchPin.running ? targetHeight : (root.useCardPopup
            ? (cardLoader.item ? cardLoader.item.Layout.minimumHeight : Kirigami.Units.gridUnit * 16)
            : fullRepItem.classicScrollable ? Kirigami.Units.gridUnit * 4 : Math.min(classicColumn.implicitHeight + Kirigami.Units.largeSpacing * 2, Kirigami.Units.gridUnit * 24))
        Layout.preferredWidth: targetWidth
        Layout.preferredHeight: targetHeight
        Layout.maximumWidth: resizeForcer.running ? targetWidth : -1
        Layout.maximumHeight: resizeForcer.running ? targetHeight : -1

        onTargetWidthChanged: resizeForcer.restart()
        onTargetHeightChanged: resizeForcer.restart()

        Timer {
            id: resizeForcer
            interval: 150
        }

        // The minimum is pinned only right after a style switch; ordinary
        // content changes keep the max-only clamp so a manually resized
        // (e.g. scrollable) popup is never grown back to the full target.
        Timer {
            id: styleSwitchPin
            interval: 150
        }
        Connections {
            target: root
            function onUseCardPopupChanged() {
                styleSwitchPin.restart()
                resizeForcer.restart()
            }
        }

        Loader {
            id: cardLoader
            anchors.fill: parent
            anchors.margins: root.useCustomBackground ? Kirigami.Units.mediumSpacing : 0
            active: root.useCardPopup
            source: "FullView.qml"
        }

        Component {
            id: classicUsageComp
            ColumnLayout {
                spacing: Kirigami.Units.smallSpacing

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Kirigami.Units.smallSpacing

                    RowLayout {
                        Layout.fillWidth: true
                        PlasmaComponents.Label {
                            text: i18n.tr("Session (5hr)")
                            font.bold: true
                        }
                        ActiveLimitDot { visible: root.sessionActive }
                        Item { Layout.fillWidth: true }
                        PlasmaComponents.Label {
                            text: Math.round(root.shown(root.sessionUsagePercent)) + "%"
                            color: root.getUsageColor(root.sessionUsagePercent, root.useTimeAware ? root.sessionTimePct : undefined, root.sessionSeverity)
                            font.bold: true
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        height: root.classicBarHeight
                        radius: root.classicBarHeight / 2
                        color: Kirigami.Theme.backgroundColor
                        border.color: Kirigami.Theme.disabledTextColor
                        border.width: 1
                        Rectangle {
                            width: parent.width * Math.min(root.shown(root.sessionUsagePercent) / 100, 1)
                            height: parent.height
                            radius: root.classicBarHeight / 2
                            color: root.getUsageColor(root.sessionUsagePercent, root.useTimeAware ? root.sessionTimePct : undefined, root.sessionSeverity)
                        }
                        Rectangle {
                            visible: root.useTimeAware && root.sessionTimePct >= 0
                            x: parent.width * Math.min(root.shownTime(root.sessionTimePct) / 100, 1) - width / 2
                            y: -Math.round(2 * root.metricsScale)
                            width: Math.max(2, Math.round(2 * root.metricsScale))
                            height: parent.height + Math.round(4 * root.metricsScale)
                            color: Kirigami.Theme.textColor
                            opacity: 0.6
                        }
                    }

                    PlasmaComponents.Label {
                        visible: root.sessionReset !== "" || root.sessionIdle
                        text: root.sessionReset === "" ? i18n.tr("Not started")
                            : i18n.tr("Resets at:") + " " + root.sessionReset + (root.sessionResetTime ? " (" + formatTimeRemaining(root.sessionResetTime) + ")" : "")
                        font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                        color: Kirigami.Theme.disabledTextColor
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Kirigami.Units.smallSpacing

                    RowLayout {
                        Layout.fillWidth: true
                        PlasmaComponents.Label {
                            text: i18n.tr("Weekly (7day)")
                            font.bold: true
                        }
                        ActiveLimitDot { visible: root.weeklyActive }
                        Item { Layout.fillWidth: true }
                        PlasmaComponents.Label {
                            text: Math.round(root.shown(root.weeklyUsagePercent)) + "%"
                            color: root.getUsageColor(root.weeklyUsagePercent, root.useTimeAware ? root.weeklyTimePct : undefined, root.weeklySeverity)
                            font.bold: true
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        height: root.classicBarHeight
                        radius: root.classicBarHeight / 2
                        color: Kirigami.Theme.backgroundColor
                        border.color: Kirigami.Theme.disabledTextColor
                        border.width: 1
                        Rectangle {
                            width: parent.width * Math.min(root.shown(root.weeklyUsagePercent) / 100, 1)
                            height: parent.height
                            radius: root.classicBarHeight / 2
                            color: root.getUsageColor(root.weeklyUsagePercent, root.useTimeAware ? root.weeklyTimePct : undefined, root.weeklySeverity)
                        }
                        Rectangle {
                            visible: root.useTimeAware && root.weeklyTimePct >= 0
                            x: parent.width * Math.min(root.shownTime(root.weeklyTimePct) / 100, 1) - width / 2
                            y: -Math.round(2 * root.metricsScale)
                            width: Math.max(2, Math.round(2 * root.metricsScale))
                            height: parent.height + Math.round(4 * root.metricsScale)
                            color: Kirigami.Theme.textColor
                            opacity: 0.6
                        }
                    }

                    PlasmaComponents.Label {
                        visible: root.weeklyReset !== ""
                        text: i18n.tr("Resets:") + " " + root.weeklyReset + (root.weeklyResetTime ? " (" + formatTimeRemaining(root.weeklyResetTime) + ")" : "")
                        font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                        color: Kirigami.Theme.disabledTextColor
                    }
                }

                ColumnLayout {
                    visible: root.dailyTarget !== null
                    Layout.fillWidth: true
                    spacing: Kirigami.Units.smallSpacing

                    RowLayout {
                        Layout.fillWidth: true
                        PlasmaComponents.Label {
                            text: i18n.tr("Today")
                            font.bold: true
                        }
                        Item { Layout.fillWidth: true }
                        PlasmaComponents.Label {
                            text: root.dailyTargetText
                            color: root.dailyTargetColor
                            font.bold: true
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        height: root.classicBarHeight
                        radius: root.classicBarHeight / 2
                        color: Kirigami.Theme.backgroundColor
                        border.color: Kirigami.Theme.disabledTextColor
                        border.width: 1
                        Rectangle {
                            width: parent.width * Math.min(root.dailyTargetShown / 100, 1)
                            height: parent.height
                            radius: root.classicBarHeight / 2
                            color: root.dailyTargetColor
                        }
                    }

                    PlasmaComponents.Label {
                        text: root.dailyTarget ? i18n.tr("Left today (weekly limit):") + " " + Math.round(root.dailyTarget.leftToday) + "%" : ""
                        font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                        color: Kirigami.Theme.disabledTextColor
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                    }

                    PlasmaComponents.Label {
                        text: !root.dailyTarget ? ""
                            : i18n.tr("Weekly target by end of today:") + " " + Math.round(root.dailyTarget.target) + "% ("
                                + i18n.tr(root.showRemaining ? "left" : "used") + " "
                                + Math.round(root.shown(root.dailyTarget.weeklyUsed)) + "%)"
                        font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                        color: Kirigami.Theme.disabledTextColor
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                    }

                    PlasmaComponents.Label {
                        visible: root.dailyTarget !== null && root.dailyTarget.since !== null
                        text: visible ? i18n.tr("Counted from:") + " " + Qt.formatTime(new Date(root.dailyTarget.since), "hh:mm") : ""
                        font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                        color: Kirigami.Theme.disabledTextColor
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                    }

                    PlasmaComponents.Label {
                        text: root.dailyTarget ? i18n.tr("Workdays left:") + " " + root.dailyTarget.workdaysLeft : ""
                        font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                        color: Kirigami.Theme.disabledTextColor
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                    }
                }
            }
        }

        Component {
            id: classicModelsComp
            ColumnLayout {
                spacing: Kirigami.Units.smallSpacing

                PlasmaComponents.Label {
                    text: i18n.tr("By Model (Weekly)")
                    font.bold: true
                    font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                }

                Repeater {
                    model: root.modelLimits

                    ColumnLayout {
                        id: classicModelBlock
                        required property var modelData
                        readonly property real limitTimePct: root.modelTimePct(modelData)
                        Layout.fillWidth: true
                        spacing: Kirigami.Units.smallSpacing

                        RowLayout {
                            Layout.fillWidth: true
                            PlasmaComponents.Label {
                                text: modelData.label
                                font.bold: true
                            }
                            ActiveLimitDot { visible: !!modelData.isActive }
                            Item { Layout.fillWidth: true }
                            PlasmaComponents.Label {
                                text: Math.round(root.shown(modelData.percent)) + "%"
                                color: root.getUsageColor(modelData.percent, root.useTimeAware ? classicModelBlock.limitTimePct : undefined, modelData.severity)
                                font.bold: true
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            height: root.classicBarHeight
                            radius: root.classicBarHeight / 2
                            color: Kirigami.Theme.backgroundColor
                            border.color: Kirigami.Theme.disabledTextColor
                            border.width: 1
                            Rectangle {
                                width: parent.width * Math.min(root.shown(modelData.percent) / 100, 1)
                                height: parent.height
                                radius: root.classicBarHeight / 2
                                color: root.getUsageColor(modelData.percent, root.useTimeAware ? classicModelBlock.limitTimePct : undefined, modelData.severity)
                            }
                            Rectangle {
                                visible: root.useTimeAware && classicModelBlock.limitTimePct >= 0
                                x: parent.width * Math.min(root.shownTime(classicModelBlock.limitTimePct) / 100, 1) - width / 2
                                y: -Math.round(2 * root.metricsScale)
                                width: Math.max(2, Math.round(2 * root.metricsScale))
                                height: parent.height + Math.round(4 * root.metricsScale)
                                color: Kirigami.Theme.textColor
                                opacity: 0.6
                            }
                        }

                        PlasmaComponents.Label {
                            property string resetNote: root.limitResetNote(modelData)
                            visible: resetNote !== ""
                            text: i18n.tr("Resets:") + " " + resetNote
                            font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                            color: Kirigami.Theme.disabledTextColor
                        }
                    }
                }

                PlasmaComponents.Label {
                    visible: root.modelLimits.length === 0
                    text: i18n.tr("No model breakdown available")
                    font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                    color: Kirigami.Theme.disabledTextColor
                    font.italic: true
                }
            }
        }

        Component {
            id: classicExtraComp
            ColumnLayout {
                spacing: Kirigami.Units.smallSpacing

                PlasmaComponents.Label {
                    text: i18n.tr("Extra Usage")
                    font.bold: true
                    font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                }

                RowLayout {
                    Layout.fillWidth: true
                    PlasmaComponents.Label {
                        text: root.formatMoney(root.extraUsedCents) + " / " + root.extraLimitText + " " + i18n.tr("spent")
                        font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                    }
                    Item { Layout.fillWidth: true }
                    PlasmaComponents.Label {
                        visible: !root.extraUnlimited
                        text: Math.round(root.extraPercent) + "%"
                        font.bold: true
                        font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                        color: root.getUsageColor(root.extraPercent)
                    }
                }

                Rectangle {
                    visible: !root.extraUnlimited
                    Layout.fillWidth: true
                    height: Math.round(8 * root.metricsScale)
                    radius: height * 3 / 8
                    color: Kirigami.Theme.backgroundColor
                    border.color: Kirigami.Theme.disabledTextColor
                    border.width: 1
                    Rectangle {
                        width: parent.width * Math.min(root.extraPercent / 100, 1)
                        height: parent.height
                        radius: parent.radius
                        color: root.getUsageColor(root.extraPercent)
                    }
                }

                PlasmaComponents.Label {
                    visible: !root.extraEnabled && root.extraDisabledReason !== ""
                    text: i18n.tr("Disabled:") + " " + root.formatDisabledReason(root.extraDisabledReason)
                    font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                    color: Kirigami.Theme.negativeTextColor
                }
            }
        }

        Component {
            id: classicTokensComp
            ColumnLayout {
                spacing: Kirigami.Units.smallSpacing

                PlasmaComponents.Label {
                    visible: root.tokenStats.length > 0
                    text: i18n.tr("Token Stats (Today)")
                    font.bold: true
                    font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                }

                Repeater {
                    model: root.tokenStats
                    RowLayout {
                        required property var modelData
                        Layout.fillWidth: true
                        PlasmaComponents.Label {
                            text: modelData.model
                            font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                        }
                        Item { Layout.fillWidth: true }
                        PlasmaComponents.Label {
                            text: "↓" + root.formatTokens(modelData.input) + " ↑" + root.formatTokens(modelData.output)
                            font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                            color: Kirigami.Theme.disabledTextColor
                        }
                    }
                }

                TokenPie { Layout.fillWidth: true }
            }
        }

        Component {
            id: classicTrendComp
            ColumnLayout {
                spacing: Kirigami.Units.smallSpacing

                PlasmaComponents.Label {
                    text: i18n.tr("7-day trend")
                    font.bold: true
                    font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                }

                TrendChart {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 60
                    samples: root.usageSamples
                    lineColor: "#D97757"
                    resetTime: root.useTimeAware ? root.weeklyResetTime : null
                    paceColor: Qt.alpha(Kirigami.Theme.textColor, 0.5)
                }
            }
        }

        Component {
            id: classicInstallationsComp
            ColumnLayout {
                spacing: Kirigami.Units.smallSpacing

                PlasmaComponents.Label {
                    text: i18n.tr("Claude Code")
                    font.bold: true
                    font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                }

                Repeater {
                    model: root.installations
                    RowLayout {
                        required property var modelData
                        Layout.fillWidth: true
                        PlasmaComponents.Label {
                            text: modelData.name
                            font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                        }
                        Item { Layout.fillWidth: true }
                        PlasmaComponents.Label {
                            text: modelData.version
                            font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                            color: Kirigami.Theme.disabledTextColor
                        }
                    }
                }
            }
        }

        Component {
            id: classicLinksComp
            RowLayout {
                Layout.topMargin: Kirigami.Units.smallSpacing

                Item { Layout.fillWidth: true }
                Repeater {
                    model: root.parsedQuickLinks
                    PlasmaComponents.Button {
                        required property var modelData
                        text: modelData.name
                        icon.name: modelData.icon || "internet-web-browser"
                        font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                        onClicked: Qt.openUrlExternally(modelData.url)
                    }
                }
                Item { Layout.fillWidth: true }
            }
        }

        Item {
            anchors.fill: parent
            anchors.margins: root.useCustomBackground ? Kirigami.Units.mediumSpacing : 0
            visible: !root.useCardPopup

            ColumnLayout {
                id: classicColumn
                anchors.fill: parent
                anchors.margins: Kirigami.Units.largeSpacing
                spacing: Kirigami.Units.mediumSpacing

                    // Header
                    RowLayout {
                        Layout.fillWidth: true
                        PlasmaComponents.Label {
                            text: i18n.tr("Claude Usage")
                            font.bold: true
                            font.pixelSize: Kirigami.Theme.defaultFont.pixelSize * 1.3
                        }
                        ServiceStatusDot {}
                        Item { Layout.fillWidth: true }
                        Rectangle {
                            Layout.preferredWidth: classicPlanLabel.implicitWidth + Kirigami.Units.smallSpacing * 2
                            Layout.preferredHeight: classicPlanLabel.implicitHeight + Kirigami.Units.smallSpacing
                            radius: 3
                            color: Kirigami.Theme.highlightColor
                            PlasmaComponents.Label {
                                id: classicPlanLabel
                                anchors.centerIn: parent
                                text: root.planName
                                font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                                color: Kirigami.Theme.highlightedTextColor
                            }
                        }
                    }

                    // Scrollable middle content
                    Flickable {
                        id: classicFlickable
                        Layout.fillWidth: true
                        Layout.fillHeight: fullRepItem.classicScrollable
                        Layout.preferredHeight: classicScrollContent.implicitHeight
                        contentHeight: classicScrollContent.implicitHeight
                        clip: true
                        interactive: contentHeight > height
                        boundsBehavior: Flickable.StopAtBounds

                        PlasmaComponents.ScrollBar.vertical: PlasmaComponents.ScrollBar {
                            id: classicScrollBar
                            policy: classicFlickable.contentHeight > classicFlickable.height
                                ? PlasmaComponents.ScrollBar.AsNeeded
                                : PlasmaComponents.ScrollBar.AlwaysOff
                            leftInset: 0
                            rightInset: 0
                            rightPadding: 0
                        }

                        ColumnLayout {
                            id: classicScrollContent
                            // Not tied to the bar's visibility (see FullView.qml), so the
                            // strip is always kept free: the classic popup's height is
                            // capped, so its bar shows often, and its rows have no
                            // margin to the right-aligned values it would cover.
                            width: classicFlickable.width - classicScrollBar.width
                            spacing: 0

                    // Error message
                    Rectangle {
                        visible: root.errorMsg !== "" && !root.hasTokenError && !root.hasRateLimitError
                        Layout.fillWidth: true
                        Layout.preferredHeight: classicErrorCol.implicitHeight + Kirigami.Units.largeSpacing
                        radius: 5
                        color: Kirigami.Theme.negativeBackgroundColor

                        ColumnLayout {
                            id: classicErrorCol
                            anchors.fill: parent
                            anchors.margins: Kirigami.Units.smallSpacing

                            PlasmaComponents.Label {
                                Layout.fillWidth: true
                                text: "⚠ " + root.errorTitle
                                color: Kirigami.Theme.negativeTextColor
                                font.bold: true
                                wrapMode: Text.WordWrap
                            }
                            PlasmaComponents.Label {
                                Layout.fillWidth: true
                                visible: text !== ""
                                text: root.baseUrl
                                    ? i18n.tr("Check base URL and API key in widget settings")
                                    : (root.signedOut
                                        ? root.signInHint
                                        : (root.usageUnsafe ? "" : i18n.tr("Will retry automatically")))
                                font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                                color: Kirigami.Theme.negativeTextColor
                                wrapMode: Text.WordWrap
                            }
                            PlasmaComponents.Button {
                                visible: root.signedOut && !root.baseUrl && !root.claudeCliMissing
                                text: i18n.tr("Sign in")
                                icon.name: "utilities-terminal"
                                onClicked: root.launchInTerminal("claude auth login")
                            }
                            PlasmaComponents.Button {
                                visible: root.signedOut && root.showCliMissing
                                text: i18n.tr("Install Claude Code")
                                icon.name: "internet-web-browser"
                                onClicked: Qt.openUrlExternally(root.claudeInstallUrl)
                            }
                        }
                    }

                    // Network error notice (cached data still shown)
                    Rectangle {
                        visible: root.hasNetworkError
                        Layout.fillWidth: true
                        Layout.preferredHeight: classicNetErrorLabel.implicitHeight + Kirigami.Units.largeSpacing
                        radius: 5
                        color: Kirigami.Theme.neutralBackgroundColor

                        PlasmaComponents.Label {
                            id: classicNetErrorLabel
                            anchors.fill: parent
                            anchors.margins: Kirigami.Units.smallSpacing
                            text: "⚠ " + i18n.tr("Network error - showing cached data")
                            color: Kirigami.Theme.neutralTextColor
                            font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                            wrapMode: Text.WordWrap
                        }
                    }

                    // Token error
                    Rectangle {
                        visible: root.hasTokenError
                        Layout.fillWidth: true
                        Layout.preferredHeight: classicTokenErrorCol.implicitHeight + Kirigami.Units.largeSpacing
                        radius: 5
                        color: Kirigami.Theme.negativeBackgroundColor

                        ColumnLayout {
                            id: classicTokenErrorCol
                            anchors.fill: parent
                            anchors.margins: Kirigami.Units.smallSpacing
                            spacing: Kirigami.Units.smallSpacing

                            PlasmaComponents.Label {
                                text: "⚠ " + i18n.tr("Re-login required")
                                color: Kirigami.Theme.negativeTextColor
                                font.bold: true
                            }

                            PlasmaComponents.Button {
                                visible: !root.claudeCliMissing
                                text: i18n.tr("Open Claude")
                                icon.name: "utilities-terminal"
                                onClicked: root.launchInTerminal("claude")
                            }
                            PlasmaComponents.Button {
                                visible: root.claudeCliMissing
                                text: i18n.tr("Install Claude Code")
                                icon.name: "internet-web-browser"
                                onClicked: Qt.openUrlExternally(root.claudeInstallUrl)
                            }
                        }
                    }

                    // Rate limit error
                    Rectangle {
                        visible: root.hasRateLimitError
                        Layout.fillWidth: true
                        Layout.preferredHeight: classicRateLimitCol.implicitHeight + Kirigami.Units.largeSpacing
                        radius: 5
                        color: Kirigami.Theme.negativeBackgroundColor

                        ColumnLayout {
                            id: classicRateLimitCol
                            anchors.fill: parent
                            anchors.margins: Kirigami.Units.smallSpacing
                            spacing: Kirigami.Units.smallSpacing

                            PlasmaComponents.Label {
                                text: "⚠ " + i18n.tr("Rate limited")
                                color: Kirigami.Theme.negativeTextColor
                                font.bold: true
                            }

                            PlasmaComponents.Label {
                                text: i18n.tr("Auto-retry in") + " " + Math.round(root.rateLimitBackoffMs / 60000) + " min"
                                font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                                color: Kirigami.Theme.negativeTextColor
                            }
                        }
                    }

                    ServiceStatusCard {
                        classic: true
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        height: 1
                        color: Kirigami.Theme.disabledTextColor
                        opacity: 0.3
                    }

                    // Dynamic classic sections via cardOrder
                    Repeater {
                        model: {
                            void(root.extraVisible, root.tokenStats, root.modelTokens, root.usageSamples, root.installations, root.parsedQuickLinks)
                            return fullRepItem.classicCardOrder.filter(function(c) {
                                return c.enabled && fullRepItem.classicCardComponents[c.id] !== undefined && fullRepItem.classicCardVisible(c.id)
                            })
                        }
                        delegate: ColumnLayout {
                            required property var modelData
                            required property int index
                            Layout.fillWidth: true
                            spacing: 0

                            Rectangle {
                                visible: index > 0
                                Layout.fillWidth: true
                                Layout.topMargin: 2
                                Layout.bottomMargin: 2
                                height: 1
                                color: Kirigami.Theme.disabledTextColor
                                opacity: 0.3
                            }

                            Loader {
                                Layout.fillWidth: true
                                sourceComponent: fullRepItem.classicCardComponents[modelData.id] || null
                            }
                        }
                    }

                    PlasmaComponents.Label {
                        visible: (Plasmoid.configuration.refreshInterval || 5) < 5
                        text: "⚠ " + i18n.tr("Values under 5 min may cause rate limiting")
                        font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                        color: Kirigami.Theme.neutralTextColor
                        font.italic: true
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                    }

                        }
                    }

                    // Footer (outside Flickable, always visible)
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.topMargin: 2
                        height: 1
                        color: Kirigami.Theme.disabledTextColor
                        opacity: 0.3
                    }

                    Rectangle {
                        visible: root.updateAvailable
                        Layout.fillWidth: true
                        Layout.preferredHeight: classicUpdateRow.implicitHeight + Kirigami.Units.smallSpacing * 2
                        radius: Kirigami.Units.cornerRadius
                        color: Qt.alpha("#D97757", 0.12)

                        RowLayout {
                            id: classicUpdateRow
                            anchors.fill: parent
                            anchors.margins: Kirigami.Units.smallSpacing

                            PlasmaComponents.Label {
                                text: "⬆ Claude Code " + root.latestVersion + " " + i18n.tr("available")
                                font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                                font.bold: true
                                color: "#D97757"
                            }
                            Item { Layout.fillWidth: true }
                            PlasmaComponents.Button {
                                text: i18n.tr("Update")
                                icon.name: "update-none"
                                font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                                onClicked: root.launchInTerminal("claude update")
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        PlasmaComponents.Label {
                            text: root.lastUpdate !== "" ? i18n.tr("Updated:") + " " + root.lastUpdate
                                : (root.hasKnownError && !root.isLoading ? "" : i18n.tr("Loading..."))
                            font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                            color: Kirigami.Theme.disabledTextColor
                        }
                        // Widget update: green pill, opens "Get New Widgets"
                        Rectangle {
                            visible: root.widgetUpdateAvailable
                            Layout.preferredWidth: classicWidgetUpdateLabel.implicitWidth + Kirigami.Units.largeSpacing
                            Layout.preferredHeight: classicWidgetUpdateLabel.implicitHeight + Kirigami.Units.smallSpacing
                            radius: height / 2
                            color: Qt.alpha(Kirigami.Theme.positiveTextColor, classicWidgetUpdateMouse.containsMouse ? 0.3 : 0.18)

                            PlasmaComponents.Label {
                                id: classicWidgetUpdateLabel
                                anchors.centerIn: parent
                                text: "⬆ " + i18n.tr("Widget update") + " " + root.widgetLatestVersion
                                font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                                font.bold: true
                                color: Kirigami.Theme.positiveTextColor
                            }

                            MouseArea {
                                id: classicWidgetUpdateMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.openWidgetUpdates()
                            }
                        }
                        Item { Layout.fillWidth: true }
                        PlasmaComponents.Button {
                            icon.name: "view-refresh"
                            text: i18n.tr("Refresh")
                            onClicked: root.refresh()
                        }
                    }

                }
            }
        }

    Timer {
        id: rateLimitRetryTimer
        interval: root.rateLimitBackoffMs
        running: root.hasRateLimitError && !root.usageUnsafe
        repeat: true
        onTriggered: {
            console.log("Claude Usage: Backoff retry, interval:", interval/1000, "s")
            loadUsage(false)
        }
    }

    // Custom endpoint: Retry-After, else 5, 10, 15 min. Claude Code's
    // /usage: 15, 30, 60 min.
    readonly property int rateLimitBackoffMs: root.rateLimitRetryMs > 0
        ? root.rateLimitRetryMs + 10000
        : (Plasmoid.configuration.baseUrl || "").trim() !== ""
            ? Math.min((root.rateLimitRetryCount + 1) * 300000, 900000)
            : [900000, 1800000, 3600000][Math.min(Math.max(root.rateLimitRetryCount - 1, 0), 2)]

    // A /usage run starts Claude Code (several seconds of CPU), so it polls
    // every 3 minutes at most; the custom endpoint keeps the 1 minute floor.
    readonly property int refreshIntervalMinutes: Math.max(Plasmoid.configuration.refreshInterval || 5,
        (Plasmoid.configuration.baseUrl || "").trim() !== "" ? 1 : 3)
    // Idle rate: with no Claude Code process running (in any visibility
    // mode) only other devices can change the usage, so Claude Code is run
    // every 30 minutes at most. A process starting fetches at once, and
    // Refresh always runs.
    readonly property int idleIntervalMinutes: 30
    readonly property int usageIntervalMs: ((Plasmoid.configuration.baseUrl || "").trim() !== "" || root.claudeProcessRunning
        ? root.refreshIntervalMinutes : Math.max(root.refreshIntervalMinutes, root.idleIntervalMinutes)) * 60000

    Timer {
        id: refreshTimer
        interval: root.usageIntervalMs
        running: !root.hasRateLimitError && !root.usageUnsafe
        repeat: true
        onTriggered: loadUsage(false)
    }

    // Today's target: the weekly limit shared evenly over the workdays of the
    // weekly window (Mon-Fri, Sun-Thu or every day), summed up to the end of
    // today. A date belongs to the window that contains its noon, so a window
    // that resets at 02:00 on a Tuesday counts that Tuesday in the next window.
    // Before the window's first workday, the target is that first workday's
    // share.
    //
    // Today's allowance is the target minus the weekly usage at the start of
    // the day, so the meter starts at 0% every morning and reaches 100% when
    // the weekly usage reaches the target. On the last workday of 66% used at
    // midnight and 70% now, that is 4 of 34: 12%, not 70%. Past the target,
    // the overshoot counts in workday shares: 150% = half a share over.
    //
    // The usage at the start of the day is the last trend sample before
    // midnight if it is less than an hour old, or if the usage has not grown
    // since it (weekly usage only grows, so it was the same at midnight).
    // Otherwise usage between that sample and the first one of today (the PC
    // was off, maybe with work done elsewhere) may belong to either day, so
    // the day counts from the first sample of today and `since` says from
    // when. Before the first sample of today it counts from the latest usage.
    //
    // On a day off with today's target already reached and nothing used today
    // there is nothing to show, so `idle` is set and the meters show a dash.
    //
    // Once the reset time has passed and no fetch has brought the new one in
    // yet, the next window has started with nothing used in it.
    function computeDailyTarget(resetTime, weeklyUsed, samples, days, now) {
        if (!resetTime) return null
        var week = 604800000
        var end = resetTime.getTime()
        if (now >= end) {
            end += Math.floor((now - end) / week + 1) * week
            weeklyUsed = 0
        }
        var start = end - week
        if (now < start) return null

        function counts(d) {
            var noon = new Date(d.getFullYear(), d.getMonth(), d.getDate(), 12).getTime()
            var day = d.getDay()
            var workday = days === "all" ? true
                : days === "sun-thu" ? day <= 4
                : day >= 1 && day <= 5
            return workday && noon >= start && noon < end
        }
        var first = new Date(start)
        var today = new Date(now)
        var todayMidnight = new Date(today.getFullYear(), today.getMonth(), today.getDate()).getTime()
        var total = 0
        var done = 0
        for (var i = -1; i < 9; i++) {
            var d = new Date(first.getFullYear(), first.getMonth(), first.getDate() + i)
            if (!counts(d)) continue
            total++
            if (d.getTime() <= todayMidnight) done++
        }
        if (total === 0) return null
        var share = 100 / total
        var target = Math.max(done, 1) * share

        var dayStart = Math.max(todayMidnight, start)
        var startUsed = 0
        var since = null
        if (dayStart > start) {
            var beforeMidnight = null
            var firstToday = null
            var list = samples || []
            for (var j = list.length - 1; j >= 0; j--) {
                var sample = list[j]
                if (sample.t < start || sample.t > now) continue
                if (sample.t <= dayStart) {
                    beforeMidnight = sample
                    break
                }
                firstToday = sample
            }
            var firstUsed = firstToday ? firstToday.weekly : weeklyUsed
            if (beforeMidnight && (dayStart - beforeMidnight.t <= 3600000 || beforeMidnight.weekly >= firstUsed)) {
                startUsed = beforeMidnight.weekly
            } else {
                startUsed = firstUsed
                if (firstToday) since = firstToday.t
            }
        }
        startUsed = Math.min(startUsed, weeklyUsed)

        var idle = !counts(today) && startUsed >= target && weeklyUsed <= startUsed
        var pct = idle ? 0
            : weeklyUsed >= target ? 100 + (weeklyUsed - target) / share * 100
            : (weeklyUsed - startUsed) / (target - startUsed) * 100
        return {
            target: target,
            pct: pct,
            idle: idle,
            weeklyUsed: weeklyUsed,
            leftToday: Math.max(0, target - weeklyUsed),
            since: since,
            workdaysLeft: total - done + (counts(today) ? 1 : 0)
        }
    }

    // Elapsed-time percentage for a model limit, using its own reset window
    // when present (5h if group === "session", otherwise 7d).
    function modelTimePct(entry) {
        if (entry && entry.resetsAt > 0) {
            var periodMs = entry.group === "session" ? 18000000 : 604800000
            return elapsedPct(new Date(entry.resetsAt), periodMs)
        }
        return root.weeklyTimePct
    }

    function elapsedPct(resetTime, periodMs) {
        if (!resetTime) return -1
        var remaining = resetTime.getTime() - root.nowTick
        if (remaining <= 0 || remaining > periodMs) return -1
        return Math.max(0, Math.min(100, (periodMs - remaining) / periodMs * 100))
    }

    // Level 0 = ok, 1 = warn, 2 = bad. The server severity can only raise it.
    function getUsageColor(percent, timePct, severity) {
        var level
        if (timePct === undefined || timePct === null || timePct < 0) {
            level = percent < 50 ? 0 : (percent < 80 ? 1 : 2)
        } else {
            level = (percent >= 100 || percent > timePct) ? 2 : (percent > timePct * 0.75 ? 1 : 0)
        }
        level = Math.max(level, severityLevel(severity))
        return [Kirigami.Theme.positiveTextColor, Kirigami.Theme.neutralTextColor, Kirigami.Theme.negativeTextColor][level]
    }

    // Whitelist known severities so unknown benign values (e.g. "info", "ok")
    // do not turn rings red; local thresholds still apply.
    function severityLevel(severity) {
        var s = String(severity || "").toLowerCase()
        if (s === "warning") return 1
        if (s === "critical" || s === "exceeded") return 2
        return 0
    }

    // Amounts come in minor units (cents) of the account's own currency
    function formatMoney(minor) {
        var value = (minor / Math.pow(10, root.extraDecimals)).toFixed(root.extraDecimals)
        return root.extraCurrency === "USD" ? "$" + value : value + " " + root.extraCurrency
    }

    function formatDisabledReason(reason) {
        var map = {
            "out_of_credits": i18n.tr("Out of credits"),
            "spend_limit_reached": i18n.tr("Spend limit reached"),
            "billing_disabled": i18n.tr("Billing disabled")
        }
        return map[reason] || String(reason || "").replace(/_/g, " ")
    }

    function checkFieldAlert(field, label, percent, timePct, thresholds) {
        var last = root.alertedThresholds[field] || 0

        if (percent < thresholds[0]) {
            if (last !== 0) {
                var updated = root.alertedThresholds
                updated[field] = 0
                root.alertedThresholds = updated
                if (last >= 95 && percent < 20) {
                    sendNotification(i18n.tr("Quota Reset"), label + ": " + i18n.tr("quota has been reset. Claude is ready to use again."))
                }
            }
            return
        }

        var crossed = 0
        for (var i = 0; i < thresholds.length; i++) {
            if (percent >= thresholds[i]) crossed = thresholds[i]
        }
        if (crossed <= last) return

        var updatedUp = root.alertedThresholds
        updatedUp[field] = crossed
        root.alertedThresholds = updatedUp

        if (root.useTimeAware && crossed < 90 && timePct >= 0 && percent <= timePct) return

        sendNotification(i18n.tr("Usage Notice"), label + " " + i18n.tr("usage has reached") + " " + Math.round(percent) + "%")
    }

    function checkAlerts() {
        if (!root.sessionIdle)
            checkFieldAlert("session", i18n.tr("Session (5hr)"), root.sessionUsagePercent, root.sessionTimePct, [50, 80, 95])
        checkFieldAlert("weekly", i18n.tr("Weekly (7day)"), root.weeklyUsagePercent, root.weeklyTimePct, [95])
        if (root.extraEnabled && root.extraLimitCents > 0) {
            checkFieldAlert("extra", i18n.tr("Extra Usage"), root.extraPercent, -1, [50, 80, 95])
        }
    }

    function modelRank(id) {
        var families = ["fable", "opus", "sonnet", "haiku"]
        var lower = id.toLowerCase()
        for (var i = 0; i < families.length; i++) {
            if (lower.indexOf(families[i]) !== -1) return i
        }
        return families.length
    }

    function modelVersion(id) {
        var m = id.toLowerCase().match(/(?:fable|opus|sonnet|haiku)[-_ ]?(\d+(?:[.-]\d+)?)/)
        return m ? parseFloat(m[1].replace("-", ".")) : 0
    }

    function sortModels(list, idField) {
        list.sort(function(a, b) {
            var ra = modelRank(a[idField]), rb = modelRank(b[idField])
            if (ra !== rb) return ra - rb
            return modelVersion(b[idField]) - modelVersion(a[idField])
        })
        return list
    }

    function prettyModelName(id) {
        var m = id.match(/(fable|opus|sonnet|haiku)[-_ ]?(\d+(?:[.-]\d+)?)?/i)
        if (!m) return id
        var family = m[1].charAt(0).toUpperCase() + m[1].slice(1).toLowerCase()
        var version = (m[2] || "").replace("-", ".")
        return version ? family + " " + version : family
    }

    function formatTokens(n) {
        if (n >= 1e9) return (n / 1e9).toFixed(1) + "B"
        if (n >= 1e6) return (n / 1e6).toFixed(1) + "M"
        if (n >= 1e3) return (n / 1e3).toFixed(1) + "k"
        return "" + n
    }

    function modelDisplayName(key) {
        if (key === "fable") return "Fable 5"
        if (key === "sonnet") return i18n.tr("Sonnet")
        if (key === "opus") return i18n.tr("Opus")
        return key.charAt(0).toUpperCase() + key.slice(1)
    }

    function modelBarColor(key, percent) {
        return key === "fable" ? "#D97757" : getUsageColor(percent)
    }

    // ===== Service status =====
    // status.claude.com, read for the two components this widget's users
    // depend on. The page headline covers every component, so a Cowork
    // incident would show as a warning here while Claude Code and the API work.
    readonly property var watchedComponents: ["Claude Code", "Claude API (api.anthropic.com)"]
    property var serviceIssues: []
    property string serviceIncident: ""
    property double serviceCheckedAt: 0
    // A state nobody has confirmed for a while is dropped instead of shown.
    readonly property int serviceMaxAgeMs: Math.max(1800000, Math.max(Plasmoid.configuration.refreshInterval || 5, 1) * 180000)
    readonly property bool serviceProblem: Plasmoid.configuration.enableStatusCheck !== false
        && root.serviceIssues.length > 0
        && root.nowTick - root.serviceCheckedAt <= root.serviceMaxAgeMs
    readonly property bool serviceStatusKnown: Plasmoid.configuration.enableStatusCheck !== false
        && root.serviceCheckedAt > 0
        && root.nowTick - root.serviceCheckedAt <= root.serviceMaxAgeMs
    readonly property bool serviceOutage: root.serviceProblem && root.serviceIssues.some(function(c) {
        return c.status === "partial_outage" || c.status === "major_outage"
    })

    Plasma5Support.DataSource {
        id: serviceStatusChecker
        engine: "executable"
        interval: Math.max(Plasmoid.configuration.refreshInterval || 5, 1) * 60000
        connectedSources: Plasmoid.configuration.enableStatusCheck !== false
            ? ["curl -sS" + curlProxyArg() + " --max-time 10 https://status.claude.com/api/v2/summary.json 2>/dev/null"] : []

        // Only the service* properties change here. Nothing connectedSources
        // depends on may change inside the handler (see authWatcher).
        onNewData: function(sourceName, data) {
            var stdout = (data["stdout"] || "").trim()
            if (stdout === "") return
            try {
                root.applyServiceStatus(JSON.parse(stdout))
            } catch (e) {
                console.log("Claude Usage: service status parse error:", e)
            }
        }
    }

    // Maintenance is planned and announced in advance, so it is not shown.
    // Every other status except "operational" is a problem, including values
    // Statuspage adds later.
    function applyServiceStatus(summary) {
        var components = summary && Array.isArray(summary.components) ? summary.components : null
        if (!components) return
        // Components with the same status share one entry, so an outage of
        // both reads "Claude API, Claude Code: Major outage" once.
        var issues = []
        var affected = []
        for (var i = 0; i < components.length; i++) {
            var c = components[i] || {}
            if (root.watchedComponents.indexOf(c.name) >= 0
                    && c.status !== "operational" && c.status !== "under_maintenance") {
                affected.push(c.name)
                // "Claude API (api.anthropic.com)" is shown as "Claude API".
                var name = String(c.name).replace(/\s*\(.*\)$/, "")
                var same = issues.filter(function(issue) { return issue.status === String(c.status) })
                if (same.length > 0)
                    same[0].name += ", " + name
                else
                    issues.push({ name: name, status: String(c.status) })
            }
        }
        // The title of the first incident that names an affected component.
        var incidents = Array.isArray(summary.incidents) ? summary.incidents : []
        var incident = ""
        for (var j = 0; j < incidents.length && affected.length > 0 && incident === ""; j++) {
            var parts = (incidents[j] || {}).components
            if (!Array.isArray(parts)) continue
            for (var k = 0; k < parts.length; k++) {
                if (affected.indexOf((parts[k] || {}).name) >= 0) {
                    incident = String(incidents[j].name || "")
                    break
                }
            }
        }
        root.serviceIssues = issues
        root.serviceIncident = incident
        root.serviceCheckedAt = Date.now()
    }

    function serviceStatusText(status) {
        if (status === "degraded_performance") return i18n.tr("Degraded performance")
        if (status === "partial_outage") return i18n.tr("Partial outage")
        if (status === "major_outage") return i18n.tr("Major outage")
        return i18n.tr("Service disruption")
    }

    // ===== Widget update check =====
    // Asks the KDE Store (the same data Discover uses) for this widget's latest
    // version once a day. Only a low-key label in the popup footer shows it.
    readonly property string storeProductId: "2331316"
    readonly property string widgetVersion: Plasmoid.metaData.version || ""
    property string widgetLatestVersion: ""
    readonly property bool widgetUpdateAvailable: Plasmoid.configuration.checkWidgetUpdates !== false
        && root.widgetVersion !== "" && root.widgetLatestVersion !== ""
        && isNewerVersion(root.widgetLatestVersion, root.widgetVersion)

    Plasma5Support.DataSource {
        id: widgetUpdateChecker
        engine: "executable"
        connectedSources: []

        onNewData: function(sourceName, data) {
            var stdout = data["stdout"] || ""
            disconnectSource(sourceName)
            var m = stdout.match(/<content[^>]*>[\s\S]*?<version>([^<]+)<\/version>/)
            if (m) {
                root.widgetLatestVersion = m[1].trim()
                widgetUpdateTimer.interval = 86400000
                console.log("Claude Usage: widget store version:", root.widgetLatestVersion, "installed:", root.widgetVersion)
            } else {
                // offline at login, or the Store is down: try again in an hour
                widgetUpdateTimer.interval = 3600000
            }
        }
    }

    Timer {
        id: widgetUpdateTimer
        interval: 120000   // first check shortly after login, then daily
        running: Plasmoid.configuration.checkWidgetUpdates !== false
        repeat: true
        onTriggered: widgetUpdateChecker.connectSource("curl -sS" + curlProxyArg() + " --max-time 10 https://api.kde-look.org/ocs/v1/content/data/" + root.storeProductId + " 2>/dev/null")
    }

    Plasma5Support.DataSource {
        id: widgetUpdateLauncher
        engine: "executable"
        connectedSources: []
        onNewData: function(sourceName, data) { disconnectSource(sourceName) }
    }

    // "Get New Widgets" lists the update reliably; Discover and the Store page are fallbacks.
    function openWidgetUpdates() {
        widgetUpdateLauncher.connectSource("sh -c 'if command -v knewstuff-dialog6 >/dev/null; then setsid knewstuff-dialog6 plasmoids.knsrc; "
            + "elif command -v plasma-discover >/dev/null; then setsid plasma-discover --mode update; "
            + "else xdg-open https://store.kde.org/p/" + root.storeProductId + "; fi >/dev/null 2>&1 &'")
    }

    // "Show remaining instead of used" (General tab). Only what is drawn flips;
    // colours, alerts and the trend keep working on the usage itself.
    readonly property bool showRemaining: Plasmoid.configuration.showRemaining === true
    function shown(percent) {
        return root.showRemaining ? Math.max(0, 100 - percent) : percent
    }
    // The elapsed-time marker flips with the bar, so the two still compare
    function shownTime(timePct) {
        return root.showRemaining && timePct >= 0 ? 100 - Math.min(timePct, 100) : timePct
    }
    readonly property string percentSuffix: root.showRemaining ? " " + i18n.tr("left") : ""

    function isNewerVersion(a, b) {
        var pa = a.split(".").map(Number)
        var pb = b.split(".").map(Number)
        for (var i = 0; i < 3; i++) {
            if ((pa[i] || 0) > (pb[i] || 0)) return true
            if ((pa[i] || 0) < (pb[i] || 0)) return false
        }
        return false
    }

    // While an update is shown, notice `claude update`: every 30 minutes and
    // whenever the popup opens (it used to run every minute).
    onExpandedChanged: if (root.expanded && root.updateAvailable) versionReader.connectSource("claude --version 2>/dev/null")

    Timer {
        id: versionRecheckTimer
        interval: 1800000
        running: root.updateAvailable && Plasmoid.configuration.enableUpdateCheck !== false
        repeat: true
        onTriggered: versionReader.connectSource("claude --version 2>/dev/null")
    }

    Plasma5Support.DataSource {
        id: updateChecker
        engine: "executable"
        connectedSources: []

        onNewData: function(sourceName, data) {
            var stdout = (data["stdout"] || "").trim()
            disconnectSource(sourceName)
            if (stdout.length > 2) {
                try {
                    root.latestVersion = JSON.parse(stdout).version || ""
                    console.log("Claude Usage: latest version:", root.latestVersion, "installed:", root.claudeVersion)
                } catch (e) { console.log("Claude Usage: update check parse error:", e) }
            } else {
                console.log("Claude Usage: update check failed, no response")
            }
        }
    }

    function checkForUpdate() {
        if (Plasmoid.configuration.enableUpdateCheck === false) return
        updateChecker.connectSource("curl -sS" + curlProxyArg() + " --max-time 10 https://registry.npmjs.org/@anthropic-ai/claude-code/latest 2>/dev/null")
    }

    // Reset countdown for a model limit, only when it differs from the weekly reset
    function limitResetNote(entry) {
        if (!entry || !entry.resetsAt) return ""
        if (root.weeklyResetTime && Math.abs(entry.resetsAt - root.weeklyResetTime.getTime()) < 60000) return ""
        void(root.nowTick)
        return formatTimeRemaining(new Date(entry.resetsAt))
    }

    function formatTimeRemaining(resetTime) {
        if (!resetTime) return ""
        var now = new Date()
        var diff = resetTime.getTime() - now.getTime()
        if (diff <= 0) return ""

        var hours = Math.floor(diff / (1000 * 60 * 60))
        var minutes = Math.floor((diff % (1000 * 60 * 60)) / (1000 * 60))

        if (hours > 24) {
            var days = Math.floor(hours / 24)
            hours = hours % 24
            return days + i18n.tr("d") + " " + hours + i18n.tr("h")
        } else if (hours > 0) {
            return hours + i18n.tr("h") + " " + minutes + i18n.tr("m")
        } else {
            return minutes + i18n.tr("m")
        }
    }

    // Install icon to system theme for about page
    Plasma5Support.DataSource {
        id: iconInstaller
        engine: "executable"
        connectedSources: []
        onNewData: function(sourceName, data) { disconnectSource(sourceName) }
    }

    Component.onCompleted: {
        console.log("Claude Usage: Widget loaded")
        reloadQuickLinks()
        var iconSource = Qt.resolvedUrl("../icons/claude-usage-widget.svg").toString().replace("file://", "")
        iconInstaller.connectSource("bash -c 'ICON_DIR=${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/scalable/apps && mkdir -p $ICON_DIR && cp \"" + iconSource + "\" $ICON_DIR/claude-usage-widget.svg && chmod 644 $ICON_DIR/claude-usage-widget.svg 2>/dev/null'")
        loadCache()
        versionReader.connectSource("claude --version 2>/dev/null")
        if (Plasmoid.configuration.enableUpdateCheck !== false) checkForUpdate()
        refreshTokenStats()
        loadUsage(false)
        updateProcessVisibility()
    }

    // Only use custom background on desktop, panel keeps default Plasma background
    readonly property bool isOnPanel: Plasmoid.location === PlasmaCore.Types.TopEdge
        || Plasmoid.location === PlasmaCore.Types.BottomEdge
        || Plasmoid.location === PlasmaCore.Types.LeftEdge
        || Plasmoid.location === PlasmaCore.Types.RightEdge

    readonly property bool useCustomBackground: !isOnPanel && Plasmoid.configuration.backgroundOpacity < 1.0

    // "Fully hide widget" sets HiddenStatus, which panels and the system tray honour but
    // the desktop containment does not. On the desktop, hide content and background instead.
    readonly property bool desktopHidden: !isOnPanel
        && (Plasmoid.configuration.processVisibility || "always") === "fully_hidden"
        && !root.claudeRunning

    Plasmoid.backgroundHints: (root.useCustomBackground || root.desktopHidden) ? PlasmaCore.Types.NoBackground : PlasmaCore.Types.DefaultBackground

    Rectangle {
        visible: root.useCustomBackground && !root.desktopHidden
        anchors.fill: parent
        color: "transparent"
        radius: Kirigami.Units.cornerRadius
        border.color: Qt.alpha(Kirigami.Theme.textColor, 0.15)
        border.width: 1

        Rectangle {
            anchors.fill: parent
            radius: parent.radius
            color: Kirigami.Theme.backgroundColor
            opacity: Plasmoid.configuration.backgroundOpacity
        }
    }

    Plasmoid.icon: "claude-usage-widget"
    toolTipMainText: i18n.tr("Claude Usage")
    toolTipSubText: {
        if (!root.metricsVisible)
            return root.signedOut && !root.baseUrl ? root.errorTitle + " - " + root.signInHint : root.errorMsg
        var parts = []
        if (Plasmoid.configuration.showSession !== false) {
            var sessionStr = i18n.tr("Session (5hr)") + ": " + Math.round(root.shown(root.sessionUsagePercent)) + "%" + root.percentSuffix
            var sessionRemaining = formatTimeRemaining(root.sessionResetTime)
            if (sessionRemaining) sessionStr += " (" + sessionRemaining + ")"
            parts.push(sessionStr)
        }
        if (Plasmoid.configuration.showWeekly !== false) {
            var weeklyStr = i18n.tr("Weekly (7day)") + ": " + Math.round(root.shown(root.weeklyUsagePercent)) + "%" + root.percentSuffix
            var weeklyRemaining = formatTimeRemaining(root.weeklyResetTime)
            if (weeklyRemaining) weeklyStr += " (" + weeklyRemaining + ")"
            parts.push(weeklyStr)
        }
        for (var i = 0; i < root.modelLimits.length; i++) {
            if (root.isModelShownInPanel(root.modelLimits[i].label))
                parts.push(root.modelLimits[i].label + ": " + Math.round(root.shown(root.modelLimits[i].percent)) + "%" + root.percentSuffix)
        }
        if (root.dailyTarget)
            parts.push(i18n.tr("Today") + ": " + root.dailyTargetText + (root.dailyTargetIdle ? "" : root.percentSuffix)
                + (root.dailyTarget.since !== null
                    ? " (" + i18n.tr("Counted from:") + " " + Qt.formatTime(new Date(root.dailyTarget.since), "hh:mm") + ")"
                    : ""))
        if (root.serviceProblem) {
            for (var j = 0; j < root.serviceIssues.length; j++)
                parts.push("⚠ " + root.serviceIssues[j].name + ": " + root.serviceStatusText(root.serviceIssues[j].status))
        }
        return parts.join(" | ")
    }
}
