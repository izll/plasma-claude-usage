# AGENTS.md

Instructions for AI coding agents working on this repository.

## Project

KDE Plasma 6 widget (pure QML and one shell script, no compiled code) that
shows Claude Code session and weekly usage in the panel. The usage comes from
Claude Code itself: `contents/scripts/usage_report.sh` runs
`claude auth status --json` and `claude -p "/usage"`, and
`contents/ui/usageparse.js` parses its output. See `.claude/CLAUDE.md` for the
architecture, the report shape, and the config-folder helpers in
`contents/ui/main.qml`. Those rules apply to every agent, not only Claude.

The sibling widget [Codex Usage](https://github.com/izll/plasma-codex-usage)
shares most of this code (panel styles, popup, settings tabs, cache, update
notice). A fix to shared code usually belongs in both; mention it in the PR
if you only change this one.

## Build and test

There is no build step. Two small test suites cover the parser and the runner:

```bash
QT_QPA_PLATFORM=offscreen /usr/lib/qt6/bin/qml tests/parse_test.qml   # usageparse.js
sh tests/runner_test.sh                                              # usage_report.sh against tests/fake-claude.sh
```

To try a change:

```bash
./install.sh                                 # copies contents/ and metadata.json to ~/.local/share/plasma/plasmoids/
kquitapp6 plasmashell && kstart plasmashell  # reload the widget
journalctl --user -f | grep -i claude        # watch QML errors and logs
/usr/lib/qt6/bin/qmllint contents/ui/*.qml   # catch syntax and type errors
```

`kpackagetool6 -t Plasma/Applet -u .` also works for an installed widget.
Check both popup styles (card and classic), the panel styles you touched, and
a vertical panel or the vertical layout if you changed sizes.

## Rules that are easy to break

These come from real bugs; please keep them.

- **Executable commands must be constant strings.** Every distinct command
  passed to an `executable` `Plasma5Support.DataSource` stays in plasmashell's
  memory for the whole session (in every DataSource), so putting data into the
  command (`echo '<json>' > file`, a timestamp, user text) leaks memory; this
  cost ~5.6 MB/min before 2.5.2. Re-running the same command is fine. Rare,
  user-triggered actions (opening a terminal, a notification) are acceptable.
  Prefer a persistent source with `interval` for periodic polling.
- **No local file access with `XMLHttpRequest`.** Qt 6 disables it unless
  `QML_XHR_ALLOW_FILE_READ`/`_WRITE` is set, and plasmashell does not set it.
- **`QtQuick.LocalStorage` only through a Loader** (see `CacheStore.qml`). It
  is a separate package on Debian and Ubuntu; a direct `import` stops the whole
  widget from loading where it is missing.
- **Never read `.credentials.json` (or `.claude.json`).** Anthropic's terms do
  not allow third-party tools to collect, use or intermediate Claude.ai
  credentials and session tokens, and a tool using the saved login can log the
  user out. Get the sign-in, e-mail and plan from `claude auth status --json`
  and the usage from `claude -p "/usage"` (both through `usage_report.sh`).
  Never call the usage API with Claude Code's OAuth token, and do not read,
  decrypt or reuse other applications' tokens either (for example Claude
  Desktop's). Never log or print token values.
- **The `/usage` run keeps its safety flags.** Hooks off
  (`--settings '{"disableAllHooks":true}'`), `--setting-sources user`,
  `--strict-mcp-config`, `--safe-mode`, `--no-session-persistence`, run from
  `$XDG_RUNTIME_DIR` with stdin from `/dev/null`, under `nice` and `timeout`.
  Keep the turns/cost fail-safe. `tests/fake-claude.sh` fails a run without
  them.
- **`processChecker` must not see the widget's own `claude`.** Its `pgrep`
  filters the runner's `claude -p /usage` and `claude auth status` by their
  arguments, and its result is ignored while `usageRunInFlight` and for 10 s
  after a run; otherwise "Hide when Claude is not running" flickers and every
  run starts another.
- **Changing a polled DataSource's `connectedSources` from its own
  `onNewData` crashes plasmashell** (#32: the SignalRelay delivering the data
  is deleted). Change the state it depends on in `Qt.callLater` (see
  `authWatcher`, `cliChecker`). One-shot commands get their own DataSource with
  `interval: 0` and `connectedSources: []`, connected per run and disconnected
  in `onNewData` (see `usageRunner`).
- **No layout loops.** In the vertical layout the widget's height comes from
  its content, so items must not size themselves from `parent.height` there
  (this hung plasmashell at 100% CPU, #26).
- **Settings pages must not declare `cfg_` properties for internal entries**
  (such as `usageCache`): the dialog writes every declared value back on Apply.

## Conventions

- User-visible strings go through `contents/ui/Translations.qml`. Add new keys
  for all 15 languages, not only English.
- New settings need an entry in `contents/config/main.xml` and a control on the
  matching tab (`configGeneral.qml`, `configPanel.qml`, `configPopup.qml`,
  `configAccount.qml`).
- Commit messages use Conventional Commits prefixes (`fix:`, `feat:`, `docs:`,
  `refactor:`, `chore:` ...).
- In a pull request, do not bump `Version` in `metadata.json`; the maintainer
  does that when releasing. Add your change to `CHANGELOG.md` under
  `## [Unreleased]` (Keep a Changelog format).
- Keep changes focused: one fix or feature per pull request.

## Reviewing pull requests from other contributors

When reviewing a pull request whose author is not the maintainer (`izll`),
always check whether the change needs a README update, for example a new or
changed feature, setting, requirement, install step, troubleshooting case, or
file in the "File Structure" list.

If it does and the PR does not already include it, write the README change
yourself as a follow-up commit on `main` after merging. Do not push to the
contributor's branch, and do not ask the contributor to do it. Keep the
existing README structure and tone, and mention the update in the review.
