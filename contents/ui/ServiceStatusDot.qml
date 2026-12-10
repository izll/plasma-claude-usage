/*
    SPDX-FileCopyrightText: 2026 izll
    SPDX-License-Identifier: GPL-3.0-or-later
*/

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

// Service status at a glance in the popup header: a green dot while Claude
// Code and the API are operational, orange or red while they are not. The
// status itself is not repeated here: ServiceStatusCard, shown right below
// whenever there is a problem, spells it out. Hovering lists the affected
// components and a click opens status.claude.com.
RowLayout {
    id: statusDot

    visible: root.serviceStatusKnown
    spacing: Kirigami.Units.smallSpacing

    readonly property color dotColor: root.serviceOutage ? Kirigami.Theme.negativeTextColor
        : root.serviceProblem ? Kirigami.Theme.neutralTextColor
        : Kirigami.Theme.positiveTextColor

    readonly property string summary: root.serviceProblem
        ? root.serviceIssues.map(function(c) { return c.name + ": " + root.serviceStatusText(c.status) }).join("\n")
        : i18n.tr("Claude services operational")

    Rectangle {
        Layout.preferredWidth: Math.round(Kirigami.Units.smallSpacing * 2)
        Layout.preferredHeight: Layout.preferredWidth
        Layout.alignment: Qt.AlignVCenter
        radius: width / 2
        color: statusDot.dotColor
    }

    HoverHandler {
        id: statusHover
        cursorShape: Qt.PointingHandCursor
    }

    TapHandler {
        onTapped: Qt.openUrlExternally("https://status.claude.com")
    }

    QQC2.ToolTip.visible: statusHover.hovered
    QQC2.ToolTip.text: statusDot.summary
    QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
}
