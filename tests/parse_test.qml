// Run: QT_QPA_PLATFORM=offscreen /usr/lib/qt6/bin/qml tests/parse_test.qml
// Exit status 0 when every check passes.

import QtQuick
import "../contents/ui/usageparse.js" as P
import "fixtures.js" as F

Item {
    id: t
    property int passed: 0
    property int failed: 0

    function eq(name, actual, expected) {
        var a = JSON.stringify(actual), e = JSON.stringify(expected)
        if (a === e) {
            passed++
        } else {
            failed++
            console.log("FAIL " + name + ": got " + a + ", expected " + e)
        }
    }

    function run(parts) { return P.interpretRun(P.parseRunnerOutput(F.runnerOutput(parts)), Date.parse("2026-12-14T12:00:00Z")) }

    function testHelpers() {
        eq("iso micro", P.parseIsoMs("2026-12-15T16:00:00.011529+00:00"), Date.parse("2026-12-15T16:00:00.011Z"))
        eq("iso plain", P.parseIsoMs("2026-12-15T16:00:00Z"), Date.parse("2026-12-15T16:00:00Z"))
        eq("iso null", P.parseIsoMs(null), 0)
        eq("iso junk", P.parseIsoMs("soon"), 0)
        eq("iso epoch s", P.parseIsoMs(1765814400), 1765814400000)
        eq("decimals USD", P.currencyDecimals("USD"), 2)
        eq("decimals JPY", P.currencyDecimals("JPY"), 0)
        eq("decimals krw", P.currencyDecimals("krw"), 0)
        eq("decimals null", P.currencyDecimals(null), 2)
        eq("label model", P.limitLabel(F.LIMIT_WEEKLY_FABLE), "Fable")
        eq("label surface obj", P.limitLabel(F.LIMIT_SURFACE_OBJ), "Cowork")
        eq("label surface str", P.limitLabel(F.LIMIT_SURFACE_STR), "Claude Code")
        eq("label kind", P.limitLabel({ kind: "weekly_other" }), "Weekly other")
        eq("label team weekly", P.limitLabel({ kind: "team_weekly", scope: null }), "Team weekly")
        eq("scope model", P.limitScope(F.LIMIT_WEEKLY_FABLE), "model")
        eq("scope surface", P.limitScope(F.LIMIT_SURFACE_STR), "surface")
        eq("scope none", P.limitScope({ kind: "team_daily" }), "")
        eq("plan max20", P.planName(F.AUTH_IN), "Max 20x")
        eq("plan max5", P.planName({ planTier: "max_5x", subscriptionType: "max" }), "Max 5x")
        eq("plan pro", P.planName({ planTier: "pro", subscriptionType: "pro" }), "Pro")
        eq("plan old tier", P.planName({ planTier: "default_claude_max_20x" }), "Max 20x")
        eq("plan sub only", P.planName({ subscriptionType: "team" }), "Team")
        eq("plan unknown tier", P.planName({ planTier: "enterprise_custom" }), "Enterprise Custom")
        eq("plan none", P.planName(F.AUTH_OUT), "")
    }

    function testLiveShape() {
        // Live 2026-12-14: weekly rows only, no session row, extra off
        var r = run([F.authLine(0, F.AUTH_IN),
                     "REPORT " + F.assistantLine(F.report([F.LIMIT_WEEKLY_ALL, F.LIMIT_WEEKLY_FABLE])),
                     "RESULT " + F.resultLine(), "STATUS 0 0 0"])
        eq("live state", r.state, "ok")
        eq("live email", r.account.email, "user@example.invalid")
        eq("live plan", r.account.plan, "Max 20x")
        var u = r.usage
        eq("live weekly", u.weekly, 79)
        eq("live weekly known", u.weeklyKnown, true)
        eq("live weekly severity", u.weeklySeverity, "warning")
        eq("live weekly active", u.weeklyActive, true)
        eq("live weekly reset", u.weeklyResetsAt, Date.parse("2026-12-15T16:00:00.011Z"))
        eq("live no session", [u.session, u.sessionKnown, u.sessionResetsAt, u.sessionActive, u.sessionSeverity], [0, false, 0, false, ""])
        eq("live models", u.modelLimits, [{ label: "Fable", percent: 6, isActive: false,
                                            resetsAt: Date.parse("2026-12-15T16:00:00.011Z"), severity: "normal", scope: "model", group: "weekly" }])
        eq("live modelUsage", u.modelUsage, [])
        eq("live families", [u.hasSonnet, u.hasOpus], [false, false])
        eq("live extra", u.extra, { enabled: false, unlimited: false, usedCents: 0, limitCents: 0,
                                    currency: "USD", decimals: 2, disabledReason: "" })
    }

    function testSessionAndScopes() {
        var u = P.parseUsageReport(F.report([F.LIMIT_SESSION, F.LIMIT_WEEKLY_ALL, F.LIMIT_OPUS,
                                              F.LIMIT_SURFACE_OBJ, F.LIMIT_SURFACE_STR], F.EXTRA_USD))
        eq("session", [u.session, u.sessionKnown, u.sessionSeverity], [14, true, "normal"])
        eq("session reset", u.sessionResetsAt, Date.parse("2026-12-14T19:00:00Z"))
        eq("scoped labels", u.modelLimits.map(function(m) { return m.label }), ["Opus", "Cowork", "Claude Code"])
        eq("null reset", u.modelLimits[2].resetsAt, 0)
        eq("opus family", [u.hasOpus, u.opus, u.hasSonnet], [true, 22, false])
        eq("extra usd", u.extra, { enabled: true, unlimited: false, usedCents: 1234, limitCents: 5000,
                                   currency: "USD", decimals: 2, disabledReason: "" })
    }

    function testExtra() {
        eq("extra jpy", P.parseUsageReport(F.report([], F.EXTRA_JPY)).extra,
           { enabled: true, unlimited: false, usedCents: 2500, limitCents: 10000, currency: "JPY", decimals: 0, disabledReason: "" })
        eq("extra unlimited", P.parseUsageReport(F.report([], F.EXTRA_UNLIMITED)).extra,
           { enabled: true, unlimited: true, usedCents: 320, limitCents: 0, currency: "EUR", decimals: 2, disabledReason: "" })
        eq("extra no currency", P.parseUsageReport(F.report([], F.EXTRA_NO_CURRENCY)).extra.currency, "USD")
        eq("extra lower currency", P.parseUsageReport(F.report([], { is_enabled: true, monthly_limit: 5000, used_credits: 100, currency: "eur" })).extra,
           { enabled: true, unlimited: false, usedCents: 100, limitCents: 5000, currency: "EUR", decimals: 2, disabledReason: "" })
        eq("extra missing", P.parseUsageReport({ rate_limits: { limits: [] } }).extra.enabled, false)
    }

    function testEmptyAndNull() {
        var empty = run([F.authLine(0, F.AUTH_IN), "REPORT " + F.assistantLine(F.report([])),
                         "RESULT " + F.resultLine(), "STATUS 0 0 0"])
        eq("limits [] ok", empty.state, "ok")
        eq("limits [] zero", [empty.usage.weekly, empty.usage.weeklyKnown, empty.usage.modelLimits.length], [0, false, 0])

        var nullLimits = run([F.authLine(0, F.AUTH_IN), "REPORT " + F.assistantLine(F.report(null)),
                              "RESULT " + F.resultLine(), "STATUS 0 0 0"])
        eq("limits null", nullLimits.state, "unavailable")
        eq("limits null account kept", nullLimits.account.plan, "Max 20x")

        var limited = run([F.authLine(0, F.AUTH_IN), "REPORT " + F.assistantLine(F.report(null)),
                           "RESULT " + F.resultLine({ text: "Usage is rate limited until 5:00pm" }), "STATUS 0 0 0"])
        eq("limits null rate limited", limited.state, "ratelimited")
        var lastKnown = run([F.authLine(0, F.AUTH_IN), "REPORT " + F.assistantLine(F.report(null)),
                             "RESULT " + F.resultLine({ text: "Showing last-known usage" }), "STATUS 0 0 0"])
        eq("limits null last-known", lastKnown.state, "ratelimited")
        // review #3d: a tip that merely mentions rate limits is not a rate limit
        var tip = run([F.authLine(0, F.AUTH_IN), "REPORT " + F.assistantLine(F.report(null)),
                       "RESULT " + F.resultLine({ text: "Tip: avoid hitting your rate limit, run /clear. Too many requests? Usage is rate limited" }),
                       "STATUS 0 0 0"])
        eq("limits null tip text", tip.state, "unavailable")

        // review #3f: rate_limits null with a good sign-in is no data, not re-login
        var nullRates = run([F.authLine(0, F.AUTH_IN), "REPORT " + F.assistantLine(F.report()),
                             "RESULT " + F.resultLine(), "STATUS 0 0 0"])
        eq("rate_limits null", nullRates.state, "unavailable")
        // review #3a: usage_report null
        var nullReport = run([F.authLine(0, F.AUTH_IN), "REPORT " + F.assistantLine(null),
                              "RESULT " + F.resultLine(), "STATUS 0 0 0"])
        eq("usage_report null", nullReport.state, "network")

        var apiKey = run([F.authLine(0, F.AUTH_APIKEY), "REPORT " + F.assistantLine(F.report()),
                          "RESULT " + F.resultLine(), "STATUS 0 0 0"])
        eq("rate_limits null api key", apiKey.state, "notsubscription")
        eq("parse null report", P.parseUsageReport(null), null)
    }

    function testStates() {
        eq("nocli", run(["NOCLI"]).state, "nocli")
        var out = run([F.authLine(1, F.AUTH_OUT)])
        eq("signed out", [out.state, out.reason], ["signedout", ""])
        var expired = run([F.authLine(1, F.AUTH_OUT_EXPIRED)])
        eq("sign-in expired", [expired.state, expired.reason], ["signedout", "time_limit"])
        eq("auth no json", run(["AUTH 1 error: unknown command 'auth'"]).state, "tooold")
        // review #3b: a timed-out auth status is a network state; JSON after junk is read
        eq("auth timeout", run(["AUTH 124 "]).state, "network")
        var junk = run(["AUTH 0 Welcome back! motd text " + JSON.stringify(F.AUTH_IN),
                        "REPORT " + F.assistantLine(F.report([F.LIMIT_WEEKLY_ALL])), "RESULT " + F.resultLine(), "STATUS 0 0 0"])
        eq("auth junk before json", [junk.state, junk.account.plan], ["ok", "Max 20x"])
        // review #3f: re-login only for an expired sign-in or a failed authentication
        var authExpired = JSON.parse(JSON.stringify(F.AUTH_IN))
        authExpired.loginExpiresAt = "2020-01-01T00:00:00Z"
        eq("signed in but expired", run([F.authLine(0, authExpired), "STATUS 0 0 0"]).state, "tokenerror")
        eq("stderr auth failure", run([F.authLine(0, F.AUTH_IN), "STDERR API Error: authentication_failed", "STATUS 1 0 0"]).state, "tokenerror")
        // review #3c: an older claude rejecting a flag
        var old = run([F.authLine(0, F.AUTH_IN), "STDERR error: unknown option '--safe-mode'", "STATUS 1 0 0"])
        eq("unknown option", old.state, "tooold")
        eq("no private state folder", run([F.authLine(0, F.AUTH_IN), "ERROR state folder is a link"]).state, "network")
        eq("no auth line", run(["STATUS 0 0 0"]).state, "network")

        // Signed in, /usage answered without usage_report (older Claude Code)
        eq("no usage_report", run([F.authLine(0, F.AUTH_IN), "REPORT " + F.assistantLine(undefined),
                                   "RESULT " + F.resultLine(), "STATUS 0 0 0"]).state, "tooold")
        eq("no lines at all", run([F.authLine(0, F.AUTH_IN), "STATUS 1 0 0"]).state, "network")
        eq("timeout", run([F.authLine(0, F.AUTH_IN), "STATUS 124 0 0"]).state, "network")
        eq("killed", run([F.authLine(0, F.AUTH_IN), "STATUS 137 0 0"]).state, "network")
        eq("auth failure", run([F.authLine(0, F.AUTH_IN),
                                "RESULT " + F.resultLine({ isError: true, subtype: "error_during_execution",
                                                           text: "OAuth token has expired. Please run /login" }),
                                "STATUS 1 0 0"]).state, "tokenerror")
        eq("busy", run([F.authLine(0, F.AUTH_IN), "BUSY"]).state, "busy")
        var unsafe = run([F.authLine(0, F.AUTH_IN), "UNSAFE turns", "STATUS 0 0 0"])
        eq("unsafe marker", [unsafe.state, unsafe.reason], ["unsafe", "turns"])
        eq("unsafe turns", run([F.authLine(0, F.AUTH_IN),
                                "REPORT " + F.assistantLine(F.report([F.LIMIT_WEEKLY_ALL])),
                                "RESULT " + F.resultLine({ turns: 1 }), "STATUS 0 0 0"]).state, "unsafe")
        eq("unsafe cost", run([F.authLine(0, F.AUTH_IN),
                               "REPORT " + F.assistantLine(F.report([F.LIMIT_WEEKLY_ALL])),
                               "RESULT " + F.resultLine({ cost: 0.01 }), "STATUS 0 0 0"]).state, "unsafe")
        var cached = run([F.authLine(0, F.AUTH_IN), "HOOKS 2",
                          "REPORT " + F.assistantLine(F.report([F.LIMIT_WEEKLY_ALL])),
                          "RESULT " + F.resultLine(), "STATUS 0 1 42"])
        eq("cached ok", [cached.state, cached.cached], ["ok", true])
        var raw = P.parseRunnerOutput("HOOKS 2\r\nSTATUS 0 1 42\r\n")
        eq("protocol hooks/status", [raw.hooks, raw.status.exit, raw.status.cached, raw.status.age], [2, 0, true, 42])
        eq("protocol junk", P.parseRunnerOutput("garbage\n\nREPORT {not json\n").report, null)
    }

    function testOauthShape() {
        var u = P.parseOauthUsage(F.OAUTH_USAGE)
        eq("oauth session", [u.session, u.sessionKnown, u.sessionResetsAt], [14, true, Date.parse("2025-11-29T19:00:00Z")])
        eq("oauth weekly", [u.weekly, u.weeklyResetsAt], [89, Date.parse("2025-12-01T19:00:00Z")])
        eq("oauth legacy limits", u.modelLimits.map(function(m) { return m.label + ":" + m.percent }), ["Sonnet:31"])
        eq("oauth modelUsage", u.modelUsage, [{ key: "sonnet", percent: 31 }])
        eq("oauth families", [u.hasSonnet, u.sonnet, u.hasOpus], [true, 31, false])
        eq("oauth extra", u.extra, { enabled: true, unlimited: false, usedCents: 250, limitCents: 5000,
                                     currency: "GBP", decimals: 2, disabledReason: "" })

        var v = P.parseOauthUsage(F.OAUTH_USAGE_LIMITS)
        eq("oauth limits session", [v.session, v.sessionActive, v.sessionSeverity], [20, true, "normal"])
        eq("oauth limits weekly", [v.weekly, v.weeklySeverity], [50, "warning"])
        eq("oauth limits models", v.modelLimits.map(function(m) { return m.label }), ["Sonnet"])
        eq("oauth disabled reason", [v.extra.enabled, v.extra.disabledReason, v.extra.limitCents], [false, "out_of_credits", 5000])
        eq("oauth empty", P.parseOauthUsage({}).sessionKnown, false)
    }

    Component.onCompleted: {
        var tests = [testHelpers, testLiveShape, testSessionAndScopes, testExtra, testEmptyAndNull, testStates, testOauthShape]
        for (var i = 0; i < tests.length; i++) {
            try {
                tests[i]()
            } catch (e) {
                failed++
                console.log("FAIL exception in test " + i + ": " + e + "\n" + e.stack)
            }
        }
        console.log("parse_test: " + passed + " passed, " + failed + " failed")
        Qt.exit(failed > 0 ? 1 : 0)
    }
}
