/*
    SPDX-FileCopyrightText: 2026 izll
    SPDX-License-Identifier: GPL-3.0-or-later
*/

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents
import org.kde.kirigami as Kirigami

// Service status at a glance in the popup header: a green dot while Claude
// Code and the API are operational, orange or red with the status while they
// are not. A click opens status.claude.com; ServiceStatusCard has the details.
RowLayout {
    id: statusDot

    visible: root.serviceStatusKnown
    spacing: Kirigami.Units.smallSpacing
    // Shrinks before the plan badge on the right does: the status text elides.
    Layout.fillWidth: root.serviceProblem
    Layout.minimumWidth: 0

    readonly property color dotColor: root.serviceOutage ? Kirigami.Theme.negativeTextColor
        : root.serviceProblem ? Kirigami.Theme.neutralTextColor
        : Kirigami.Theme.positiveTextColor

    // The most severe status among the affected components
    readonly property string worstStatus: {
        var order = ["major_outage", "partial_outage", "degraded_performance"]
        for (var i = 0; i < order.length; i++) {
            if (root.serviceIssues.some(function(c) { return c.status === order[i] })) return order[i]
        }
        return root.serviceIssues.length > 0 ? root.serviceIssues[0].status : ""
    }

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

    PlasmaComponents.Label {
        visible: root.serviceProblem
        text: root.serviceStatusText(statusDot.worstStatus)
        elide: Text.ElideRight
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        font.pixelSize: Kirigami.Theme.smallFont.pixelSize
        font.bold: true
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
