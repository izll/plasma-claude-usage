/*
    SPDX-FileCopyrightText: 2025 izll
    SPDX-FileCopyrightText: 2026 Hody
    SPDX-License-Identifier: GPL-3.0-or-later
*/

import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.components as PlasmaComponents
import org.kde.kirigami as Kirigami

Item {
    id: full
    clip: true

    readonly property color accent: "#D97757"
    readonly property color cardColor: Qt.alpha(Kirigami.Theme.textColor, 0.07)

    property double footerNow: Date.now()

    Timer {
        interval: 1000
        running: full.visible
        repeat: true
        onTriggered: full.footerNow = Date.now()
    }


    readonly property string statusText: {
        // An error with nothing loaded yet is shown by its card, not as "Loading..."
        if (root.lastSuccessTime <= 0) return root.hasKnownError && !root.isLoading ? "" : i18n.tr("Loading...")
        var ago = Math.max(0, Math.floor((full.footerNow - root.lastSuccessTime) / 1000))
        var duration
        if (ago < 60) duration = ago + "s"
        else if (ago < 3600) duration = Math.floor(ago / 60) + "m"
        else duration = Math.floor(ago / 3600) + "h " + Math.floor((ago % 3600) / 60) + "m"
        var text = i18n.tr("Updated {duration} ago").replace("{duration}", duration)
        var nextPoll = root.lastFetchTime + Math.max(Plasmoid.configuration.refreshInterval || 5, 1) * 60000
        if (ago >= 60 && nextPoll > full.footerNow && !root.hasRateLimitError) {
            var untilMin = Math.ceil((nextPoll - full.footerNow) / 60000)
            text += " · " + i18n.tr("Next update in {duration}").replace("{duration}", untilMin + "m")
        }
        return text
    }

    // Widen only when the rings stop fitting side by side. Scaling the
    // width by the setting outright made the popup absurdly wide well before
    // anything actually needed the room -- the text and bars never grow
    // sideways, only the rings do.
    readonly property int usageRings: root.dailyTarget !== null ? 3 : 2
    Layout.minimumWidth: Math.max(Kirigami.Units.gridUnit * 19,
                                  full.ringSize * full.usageRings + Kirigami.Units.gridUnit * (full.usageRings * 2))
    Layout.preferredWidth: Math.max(Kirigami.Units.gridUnit * 21,
                                    full.ringSize * full.usageRings + Kirigami.Units.gridUnit * (full.usageRings * 3))
    readonly property bool scrollable: Plasmoid.configuration.scrollableContent === true
    Layout.minimumHeight: full.scrollable ? Kirigami.Units.gridUnit * 4 : (mainColumn.implicitHeight + Kirigami.Units.smallSpacing * 2)
    Layout.preferredHeight: mainColumn.implicitHeight + Kirigami.Units.smallSpacing * 2

    readonly property int ringSize: Math.round(56 * root.metricsScale)
    // Same reasoning as the panel: the stroke grows more slowly than the ring,
    // so a larger ring reads as finer rather than merely magnified.
    readonly property int ringLineWidth: Math.max(3, Math.round(5 + (full.ringSize - 56) * 0.06))
    readonly property int barHeight: Math.round(6 * root.metricsScale)

    property var cardOrder: []

    function parseCardOrder() {
        try {
            cardOrder = JSON.parse(Plasmoid.configuration.cardOrder || "[]")
        } catch (e) {
            cardOrder = []
        }
        if (cardOrder.length === 0) {
            cardOrder = [
                {id: "account", enabled: true},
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

    Component.onCompleted: parseCardOrder()
    Connections {
        target: Plasmoid.configuration
        function onCardOrderChanged() { full.parseCardOrder() }
    }

    function isCardContentVisible(cardId) {
        switch (cardId) {
            case "account": return root.accountEmail !== "" || root.planName !== ""
            case "usage": return true
            case "models": return root.modelUsage.length > 0 || root.modelLimits.length > 0
            case "extra": return root.extraVisible
            case "tokens": return root.tokenStats.length > 0 || root.modelTokens.length > 0
            case "trend": return root.usageSamples.length >= 2
            case "installations": return root.installations.length > 0
            case "links": return root.parsedQuickLinks.length > 0
            default: return true
        }
    }

    property var cardComponents: ({
        "account": cardAccountComp,
        "usage": cardUsageComp,
        "models": cardModelsComp,
        "extra": cardExtraComp,
        "tokens": cardTokensComp,
        "trend": cardTrendComp,
        "installations": cardInstallationsComp,
        "links": cardLinksComp
    })

    // ===== Card Component definitions =====

    Component {
        id: cardAccountComp
        Rectangle {
            visible: root.accountEmail !== "" || root.planName !== ""
            Layout.fillWidth: true
            radius: Kirigami.Units.cornerRadius
            color: full.cardColor
            implicitHeight: visible ? accountInner.implicitHeight + Kirigami.Units.mediumSpacing * 2 : 0

            ColumnLayout {
                id: accountInner
                anchors.fill: parent
                anchors.margins: Kirigami.Units.mediumSpacing
                spacing: Kirigami.Units.smallSpacing

                PlasmaComponents.Label {
                    font.pixelSize: Kirigami.Theme.smallFont.pixelSize - 1
                    font.capitalization: Font.AllUppercase
                    font.letterSpacing: 1.2; font.bold: true; opacity: 0.55
                    text: i18n.tr("Account")
                }

                RowLayout {
                    visible: root.accountEmail !== ""
                    Layout.fillWidth: true
                    PlasmaComponents.Label { text: i18n.tr("Email"); opacity: 0.65 }
                    Item { Layout.fillWidth: true }
                    PlasmaComponents.Label {
                        text: root.accountEmail
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignRight
                    }
                }

                RowLayout {
                    visible: root.planName !== ""
                    Layout.fillWidth: true
                    PlasmaComponents.Label { text: i18n.tr("Plan"); opacity: 0.65 }
                    Item { Layout.fillWidth: true }
                    PlasmaComponents.Label {
                        text: root.planName
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignRight
                    }
                }
            }
        }
    }

    Component {
        id: cardUsageComp
        RowLayout {
            Layout.fillWidth: true
            spacing: Kirigami.Units.mediumSpacing

            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: Kirigami.Units.cornerRadius
                color: full.cardColor
                implicitHeight: sessionCol.implicitHeight + Kirigami.Units.mediumSpacing * 2

                ColumnLayout {
                    id: sessionCol
                    anchors.fill: parent
                    anchors.margins: Kirigami.Units.mediumSpacing
                    spacing: Kirigami.Units.smallSpacing

                    UsageRing {
                        Layout.alignment: Qt.AlignHCenter
                        Layout.preferredWidth: full.ringSize; Layout.preferredHeight: full.ringSize
                        percent: root.shown(root.sessionUsagePercent)
                        ringColor: root.getUsageColor(root.sessionUsagePercent, root.useTimeAware ? root.sessionTimePct : undefined, root.sessionSeverity)
                        markerRel: root.useTimeAware && root.sessionTimePct >= 0 ? root.shownTime(root.sessionTimePct) / 100 : -1
                        lineWidth: full.ringLineWidth; showPercentSign: true; fontScale: 0.22
                    }
                    RowLayout {
                        Layout.alignment: Qt.AlignHCenter
                        spacing: Kirigami.Units.smallSpacing
                        PlasmaComponents.Label {
                            text: i18n.tr("Session (5hr)")
                            font.bold: true; font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                        }
                        ActiveLimitDot { visible: root.sessionActive }
                    }
                    PlasmaComponents.Label {
                        Layout.alignment: Qt.AlignHCenter
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        visible: root.sessionIdle || (root.sessionResetTime !== null && root.formatTimeRemaining(root.sessionResetTime) !== "")
                        text: root.sessionResetTime === null ? i18n.tr("Not started")
                            : i18n.tr("resets in") + " " + root.formatTimeRemaining(root.sessionResetTime)
                        font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                        opacity: 0.65; elide: Text.ElideRight
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: Kirigami.Units.cornerRadius
                color: full.cardColor
                implicitHeight: weeklyCol.implicitHeight + Kirigami.Units.mediumSpacing * 2

                ColumnLayout {
                    id: weeklyCol
                    anchors.fill: parent
                    anchors.margins: Kirigami.Units.mediumSpacing
                    spacing: Kirigami.Units.smallSpacing

                    UsageRing {
                        Layout.alignment: Qt.AlignHCenter
                        Layout.preferredWidth: full.ringSize; Layout.preferredHeight: full.ringSize
                        percent: root.shown(root.weeklyUsagePercent)
                        ringColor: root.getUsageColor(root.weeklyUsagePercent, root.useTimeAware ? root.weeklyTimePct : undefined, root.weeklySeverity)
                        markerRel: root.useTimeAware && root.weeklyTimePct >= 0 ? root.shownTime(root.weeklyTimePct) / 100 : -1
                        lineWidth: full.ringLineWidth; showPercentSign: true; fontScale: 0.22
                    }
                    RowLayout {
                        Layout.alignment: Qt.AlignHCenter
                        spacing: Kirigami.Units.smallSpacing
                        PlasmaComponents.Label {
                            text: i18n.tr("Weekly (7day)")
                            font.bold: true; font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                        }
                        ActiveLimitDot { visible: root.weeklyActive }
                    }
                    PlasmaComponents.Label {
                        Layout.alignment: Qt.AlignHCenter
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        visible: root.weeklyResetTime !== null && root.formatTimeRemaining(root.weeklyResetTime) !== ""
                        text: i18n.tr("resets in") + " " + root.formatTimeRemaining(root.weeklyResetTime)
                        font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                        opacity: 0.65; elide: Text.ElideRight
                    }
                }
            }

            Rectangle {
                visible: root.dailyTarget !== null
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: Kirigami.Units.cornerRadius
                color: full.cardColor
                implicitHeight: todayCol.implicitHeight + Kirigami.Units.mediumSpacing * 2

                ColumnLayout {
                    id: todayCol
                    anchors.fill: parent
                    anchors.margins: Kirigami.Units.mediumSpacing
                    spacing: Kirigami.Units.smallSpacing

                    UsageRing {
                        Layout.alignment: Qt.AlignHCenter
                        Layout.preferredWidth: full.ringSize; Layout.preferredHeight: full.ringSize
                        percent: root.dailyTargetShown
                        centerText: root.dailyTargetIdle ? root.dailyTargetNumber : ""
                        ringColor: root.dailyTargetColor
                        lineWidth: full.ringLineWidth; showPercentSign: true; fontScale: 0.22
                    }
                    PlasmaComponents.Label {
                        Layout.alignment: Qt.AlignHCenter
                        text: i18n.tr("Today")
                        font.bold: true; font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                    }
                    PlasmaComponents.Label {
                        Layout.alignment: Qt.AlignHCenter
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        text: root.dailyTarget ? i18n.tr("Target:") + " " + Math.round(root.dailyTarget.target) + "%" : ""
                        font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                        opacity: 0.65; wrapMode: Text.Wrap
                    }
                }
            }
        }
    }

    Component {
        id: cardModelsComp
        Rectangle {
            visible: root.modelUsage.length > 0 || root.modelLimits.length > 0
            Layout.fillWidth: true
            radius: Kirigami.Units.cornerRadius
            color: full.cardColor
            implicitHeight: visible ? modelInner.implicitHeight + Kirigami.Units.mediumSpacing * 2 : 0

            ColumnLayout {
                id: modelInner
                anchors.fill: parent
                anchors.margins: Kirigami.Units.mediumSpacing
                spacing: Kirigami.Units.smallSpacing

                PlasmaComponents.Label {
                    font.pixelSize: Kirigami.Theme.smallFont.pixelSize - 1; font.capitalization: Font.AllUppercase
                    font.letterSpacing: 1.2; font.bold: true; opacity: 0.55
                    text: i18n.tr("By Model (Weekly)")
                }

                Repeater {
                    model: root.modelUsage.length > 0 ? root.modelUsage : root.modelLimits
                    delegate: ModelRow {
                        required property var modelData
                        readonly property string resetCountdown: root.modelUsage.length > 0 ? "" : root.limitResetNote(modelData)
                        label: root.modelUsage.length > 0 ? modelData.name : modelData.label
                        active: root.modelUsage.length === 0 && !!modelData.isActive
                        note: resetCountdown !== "" ? i18n.tr("resets in") + " " + resetCountdown : ""
                        percent: root.shown(modelData.percent)
                        barColor: (root.modelUsage.length > 0 && modelData.key === "fable")
                            ? "#D97757" : root.getUsageColor(modelData.percent, root.useTimeAware ? root.modelTimePct(modelData) : undefined, modelData.severity)
                        barHeight: full.barHeight
                    }
                }

                PlasmaComponents.Label {
                    visible: root.modelUsage.length > 0
                    text: i18n.tr("Other models aren't reported by the API yet")
                    font.pixelSize: Kirigami.Theme.smallFont.pixelSize - 1
                    font.italic: true; opacity: 0.45
                    Layout.fillWidth: true; wrapMode: Text.WordWrap
                }
            }
        }
    }

    Component {
        id: cardExtraComp
        Rectangle {
            visible: root.extraVisible
            Layout.fillWidth: true
            radius: Kirigami.Units.cornerRadius
            color: full.cardColor
            implicitHeight: visible ? extraInner.implicitHeight + Kirigami.Units.mediumSpacing * 2 : 0

            ColumnLayout {
                id: extraInner
                anchors.fill: parent
                anchors.margins: Kirigami.Units.mediumSpacing
                spacing: Kirigami.Units.smallSpacing

                PlasmaComponents.Label {
                    font.pixelSize: Kirigami.Theme.smallFont.pixelSize - 1; font.capitalization: Font.AllUppercase
                    font.letterSpacing: 1.2; font.bold: true; opacity: 0.55
                    text: i18n.tr("Extra Usage")
                }
                RowLayout {
                    Layout.fillWidth: true
                    PlasmaComponents.Label { text: root.formatMoney(root.extraUsedCents) + " / " + root.extraLimitText + " " + i18n.tr("spent") }
                    Item { Layout.fillWidth: true }
                    PlasmaComponents.Label { visible: !root.extraUnlimited; text: Math.round(root.extraPercent) + "%"; font.bold: true; color: root.getUsageColor(root.extraPercent) }
                }
                Rectangle {
                    visible: !root.extraUnlimited
                    Layout.fillWidth: true; Layout.preferredHeight: full.barHeight; radius: full.barHeight / 2
                    color: Qt.alpha(Kirigami.Theme.textColor, 0.15)
                    Rectangle {
                        width: parent.width * Math.min(root.extraPercent / 100, 1); height: parent.height; radius: parent.radius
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
    }

    Component {
        id: cardTokensComp
        Rectangle {
            visible: root.tokenStats.length > 0 || root.modelTokens.length > 0
            Layout.fillWidth: true
            radius: Kirigami.Units.cornerRadius
            color: full.cardColor
            implicitHeight: visible ? tokensInner.implicitHeight + Kirigami.Units.mediumSpacing * 2 : 0

            ColumnLayout {
                id: tokensInner
                anchors.fill: parent
                anchors.margins: Kirigami.Units.mediumSpacing
                spacing: Kirigami.Units.smallSpacing

                RowLayout {
                    visible: root.tokenStats.length > 0
                    Layout.fillWidth: true
                    PlasmaComponents.Label {
                        font.pixelSize: Kirigami.Theme.smallFont.pixelSize - 1; font.capitalization: Font.AllUppercase
                        font.letterSpacing: 1.2; font.bold: true; opacity: 0.55
                        text: i18n.tr("Today's Tokens")
                    }
                    Item { Layout.fillWidth: true }
                    PlasmaComponents.Label { text: i18n.tr("local logs"); font.pixelSize: Kirigami.Theme.smallFont.pixelSize; opacity: 0.55 }
                }

                Repeater {
                    model: root.tokenStats
                    delegate: RowLayout {
                        required property var modelData
                        Layout.fillWidth: true; spacing: Kirigami.Units.smallSpacing
                        PlasmaComponents.Label { text: modelData.name; Layout.preferredWidth: Kirigami.Units.gridUnit * 4; elide: Text.ElideRight }
                        Item { Layout.fillWidth: true }
                        PlasmaComponents.Label { text: root.formatTokens(modelData.output) + " " + i18n.tr("out"); font.pixelSize: Kirigami.Theme.smallFont.pixelSize; opacity: 0.55 }
                        PlasmaComponents.Label { text: root.formatTokens(modelData.total); font.bold: true; Layout.preferredWidth: Kirigami.Units.gridUnit * 3; horizontalAlignment: Text.AlignRight }
                    }
                }

                TokenPie { Layout.fillWidth: true }
            }
        }
    }

    Component {
        id: cardTrendComp
        Rectangle {
            visible: root.usageSamples.length >= 2
            Layout.fillWidth: true
            radius: Kirigami.Units.cornerRadius
            color: full.cardColor
            implicitHeight: visible ? trendInner.implicitHeight + Kirigami.Units.mediumSpacing * 2 : 0

            ColumnLayout {
                id: trendInner
                anchors.fill: parent
                anchors.margins: Kirigami.Units.mediumSpacing
                spacing: Kirigami.Units.smallSpacing

                RowLayout {
                    Layout.fillWidth: true
                    PlasmaComponents.Label {
                        font.pixelSize: Kirigami.Theme.smallFont.pixelSize - 1; font.capitalization: Font.AllUppercase
                        font.letterSpacing: 1.2; font.bold: true; opacity: 0.55
                        text: i18n.tr("7-day trend")
                    }
                    Item { Layout.fillWidth: true }
                    PlasmaComponents.Label { text: i18n.tr("weekly usage"); font.pixelSize: Kirigami.Theme.smallFont.pixelSize; opacity: 0.55 }
                }

                TrendChart {
                    Layout.fillWidth: true; Layout.preferredHeight: Kirigami.Units.gridUnit * 2.2
                    samples: root.usageSamples; lineColor: full.accent
                    resetTime: root.useTimeAware ? root.weeklyResetTime : null
                    paceColor: Qt.alpha(Kirigami.Theme.textColor, 0.5)
                }
            }
        }
    }

    Component {
        id: cardInstallationsComp
        Rectangle {
            visible: root.installations.length > 0
            Layout.fillWidth: true
            radius: Kirigami.Units.cornerRadius
            color: full.cardColor
            implicitHeight: visible ? installInner.implicitHeight + Kirigami.Units.mediumSpacing * 2 : 0

            ColumnLayout {
                id: installInner
                anchors.fill: parent
                anchors.margins: Kirigami.Units.mediumSpacing
                spacing: Kirigami.Units.smallSpacing

                PlasmaComponents.Label {
                    font.pixelSize: Kirigami.Theme.smallFont.pixelSize - 1; font.capitalization: Font.AllUppercase
                    font.letterSpacing: 1.2; font.bold: true; opacity: 0.55
                    text: "Claude Code"
                }
                Repeater {
                    model: root.installations
                    delegate: RowLayout {
                        required property var modelData
                        Layout.fillWidth: true
                        PlasmaComponents.Label { text: modelData.name; opacity: 0.65 }
                        Item { Layout.fillWidth: true }
                        PlasmaComponents.Label { text: modelData.version }
                    }
                }
            }
        }
    }

    Component {
        id: cardLinksComp
        Rectangle {
            visible: root.parsedQuickLinks.length > 0
            Layout.fillWidth: true
            radius: Kirigami.Units.cornerRadius
            color: full.cardColor
            implicitHeight: visible ? linksFlow.implicitHeight + Kirigami.Units.mediumSpacing * 2 : 0

            RowLayout {
                id: linksFlow
                anchors.fill: parent
                anchors.margins: Kirigami.Units.mediumSpacing
                spacing: Kirigami.Units.smallSpacing
                Item { Layout.fillWidth: true }

                Repeater {
                    model: root.parsedQuickLinks
                    delegate: Rectangle {
                        radius: Kirigami.Units.cornerRadius
                        color: linkMa.containsMouse
                            ? Qt.alpha(Kirigami.Theme.textColor, 0.15)
                            : Qt.alpha(Kirigami.Theme.textColor, 0.08)
                        implicitWidth: linkRow.implicitWidth + Kirigami.Units.mediumSpacing * 2
                        implicitHeight: linkRow.implicitHeight + Kirigami.Units.smallSpacing * 2

                        RowLayout {
                            id: linkRow
                            anchors.centerIn: parent
                            spacing: Kirigami.Units.smallSpacing
                            Kirigami.Icon {
                                source: modelData.icon || "internet-web-browser"
                                Layout.preferredWidth: Kirigami.Units.iconSizes.small
                                Layout.preferredHeight: Kirigami.Units.iconSizes.small
                            }
                            PlasmaComponents.Label {
                                text: modelData.name
                                font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                            }
                        }
                        MouseArea {
                            id: linkMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: Qt.openUrlExternally(modelData.url)
                        }
                    }
                }
                Item { Layout.fillWidth: true }
            }
        }
    }

    // ===== Main layout =====

    ColumnLayout {
        id: mainColumn
        anchors.fill: parent
        anchors.topMargin: Kirigami.Units.smallSpacing
        anchors.bottomMargin: Kirigami.Units.smallSpacing
        anchors.leftMargin: Kirigami.Units.mediumSpacing
        anchors.rightMargin: Kirigami.Units.mediumSpacing
        spacing: Kirigami.Units.smallSpacing

        // ===== Header (always shown) =====
        RowLayout {
            id: headerRow
            Layout.fillWidth: true
            spacing: Kirigami.Units.smallSpacing

            Kirigami.Icon {
                source: (Plasmoid.configuration.panelIcon || "claude") === "tile"
                    ? Qt.resolvedUrl("../icons/claude-tile.svg")
                    : Qt.resolvedUrl("../icons/claude.svg")
                Layout.preferredWidth: Kirigami.Units.iconSizes.smallMedium
                Layout.preferredHeight: Kirigami.Units.iconSizes.smallMedium
            }

            PlasmaComponents.Label {
                text: i18n.tr("Claude Usage")
                font.bold: true
                font.pixelSize: Kirigami.Theme.defaultFont.pixelSize * 1.25
            }

            ServiceStatusDot {}

            Item { Layout.fillWidth: true }

            Rectangle {
                visible: root.planName !== ""
                Layout.preferredWidth: planLabel.implicitWidth + Kirigami.Units.largeSpacing
                Layout.preferredHeight: planLabel.implicitHeight + Kirigami.Units.smallSpacing
                radius: height / 2
                color: Qt.alpha(full.accent, 0.18)

                PlasmaComponents.Label {
                    id: planLabel
                    anchors.centerIn: parent
                    text: root.planName
                    font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                    font.bold: true; color: full.accent
                }
            }
        }

        // ===== Card content =====
        Flickable {
            id: cardFlickable
            Layout.fillWidth: true
            Layout.fillHeight: full.scrollable
            Layout.preferredHeight: scrollContent.implicitHeight
            contentHeight: scrollContent.implicitHeight
            clip: true
            interactive: contentHeight > height
            boundsBehavior: Flickable.StopAtBounds

            PlasmaComponents.ScrollBar.vertical: PlasmaComponents.ScrollBar {
                id: cardScrollBar
                policy: cardFlickable.contentHeight > cardFlickable.height
                    ? PlasmaComponents.ScrollBar.AsNeeded
                    : PlasmaComponents.ScrollBar.AlwaysOff
                leftInset: 0
                rightInset: 0
                rightPadding: 0
            }

            ColumnLayout {
                id: scrollContent
                // The width must not follow the scroll bar's visibility: with
                // wrapping text the narrower content can fit again, the bar
                // hides, the wider content overflows, the bar shows... a layout
                // loop that never ends (100% CPU, the popup stops responding).
                // "Scrollable content" keeps the strip free all the time;
                // otherwise the popup grows with its content, and a bar that
                // shows up on a screen too small for it lies over the edge.
                width: cardFlickable.width - (full.scrollable ? cardScrollBar.width : 0)
                spacing: Kirigami.Units.smallSpacing

                // ===== Error cards =====
                Rectangle {
                    visible: root.errorMsg !== "" && !root.hasTokenError && !root.hasRateLimitError
                    Layout.fillWidth: true
                    radius: Kirigami.Units.cornerRadius
                    color: Qt.alpha(Kirigami.Theme.negativeTextColor, 0.12)
                    implicitHeight: errorColumn.implicitHeight + Kirigami.Units.largeSpacing * 2

                    ColumnLayout {
                        id: errorColumn
                        anchors.fill: parent
                        anchors.margins: Kirigami.Units.largeSpacing
                        spacing: Kirigami.Units.smallSpacing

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
                    radius: Kirigami.Units.cornerRadius
                    color: Qt.alpha(Kirigami.Theme.neutralTextColor, 0.12)
                    implicitHeight: cardNetErrorLabel.implicitHeight + Kirigami.Units.largeSpacing * 2

                    PlasmaComponents.Label {
                        id: cardNetErrorLabel
                        anchors.fill: parent
                        anchors.margins: Kirigami.Units.largeSpacing
                        text: "⚠ " + i18n.tr("Network error - showing cached data")
                        color: Kirigami.Theme.neutralTextColor
                        font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                        wrapMode: Text.WordWrap
                    }
                }

                Rectangle {
                    visible: root.hasTokenError
                    Layout.fillWidth: true
                    radius: Kirigami.Units.cornerRadius
                    color: Qt.alpha(Kirigami.Theme.negativeTextColor, 0.12)
                    implicitHeight: tokenErrorColumn.implicitHeight + Kirigami.Units.largeSpacing * 2

                    ColumnLayout {
                        id: tokenErrorColumn
                        anchors.fill: parent
                        anchors.margins: Kirigami.Units.largeSpacing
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

                Rectangle {
                    visible: root.hasRateLimitError
                    Layout.fillWidth: true
                    radius: Kirigami.Units.cornerRadius
                    color: Qt.alpha(Kirigami.Theme.negativeTextColor, 0.12)
                    implicitHeight: rateLimitColumn.implicitHeight + Kirigami.Units.largeSpacing * 2

                    ColumnLayout {
                        id: rateLimitColumn
                        anchors.fill: parent
                        anchors.margins: Kirigami.Units.largeSpacing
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

                ServiceStatusCard {}

                // ===== Dynamic cards from cardOrder =====
                Repeater {
                    id: cardsRepeater
                    model: full.cardOrder

                    Item {
                        id: cardWrapper
                        required property var modelData
                        required property int index

                        Layout.fillWidth: true
                        implicitHeight: cardContent.item ? cardContent.item.implicitHeight : 0
                        visible: modelData.enabled !== false && full.isCardContentVisible(modelData.id)

                        Loader {
                            id: cardContent
                            active: cardWrapper.modelData.enabled !== false
                            anchors.left: parent.left
                            anchors.right: parent.right
                            sourceComponent: full.cardComponents[cardWrapper.modelData.id] || null
                        }
                    }
                }

                // Refresh-interval warning
                PlasmaComponents.Label {
                    visible: (Plasmoid.configuration.refreshInterval || 5) < 5
                    text: "⚠ " + i18n.tr("Values under 5 min may cause rate limiting")
                    font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                    color: Kirigami.Theme.neutralTextColor
                    font.italic: true
                    Layout.fillWidth: true; wrapMode: Text.WordWrap
                }

                // ===== Footer =====
                RowLayout {
                    id: footerRow
                    Layout.fillWidth: true
                    spacing: Kirigami.Units.smallSpacing

                    Rectangle {
                        visible: root.updateAvailable
                        Layout.preferredWidth: updateLabel.implicitWidth + Kirigami.Units.largeSpacing
                        Layout.preferredHeight: updateLabel.implicitHeight + Kirigami.Units.smallSpacing
                        radius: height / 2
                        color: Qt.alpha(full.accent, 0.18)

                        PlasmaComponents.Label {
                            id: updateLabel
                            anchors.centerIn: parent
                            text: "⬆ Claude Code " + root.latestVersion + " " + i18n.tr("available")
                            font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                            font.bold: true; color: full.accent
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.launchInTerminal("claude update")
                        }
                    }

                    // Widget update: green pill, opens "Get New Widgets"
                    Rectangle {
                        visible: root.widgetUpdateAvailable
                        Layout.preferredWidth: widgetUpdateLabel.implicitWidth + Kirigami.Units.largeSpacing
                        Layout.preferredHeight: widgetUpdateLabel.implicitHeight + Kirigami.Units.smallSpacing
                        radius: height / 2
                        color: Qt.alpha(Kirigami.Theme.positiveTextColor, widgetUpdateMouse.containsMouse ? 0.3 : 0.18)

                        PlasmaComponents.Label {
                            id: widgetUpdateLabel
                            anchors.centerIn: parent
                            text: "⬆ " + i18n.tr("Widget update") + " " + root.widgetLatestVersion
                            font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                            font.bold: true
                            color: Kirigami.Theme.positiveTextColor
                        }

                        MouseArea {
                            id: widgetUpdateMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.openWidgetUpdates()
                        }
                    }

                    // fillWidth + minimumWidth 0 so the status text can actually
                    // elide. Without it the row's minimum width grows with the
                    // text ("Updated 3m ago · Next update in 2m") and pushes the
                    // whole card column past the popup edge, where clip cuts it off.
                    PlasmaComponents.Label {
                        text: full.statusText
                        font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                        opacity: 0.65; elide: Text.ElideRight
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                    }

                    PlasmaComponents.ToolButton {
                        icon.name: "view-refresh"
                        text: i18n.tr("Refresh")
                        onClicked: root.refresh()
                    }
                }
            }
        }

        Item { Layout.fillHeight: true }
    }

}
