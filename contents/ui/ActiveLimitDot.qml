/*
    SPDX-FileCopyrightText: 2026 izll
    SPDX-License-Identifier: GPL-3.0-or-later
*/

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

// Accent dot marking the limit that currently applies, with hover tooltip.
Item {
    id: dot

    readonly property int size: Math.round(Kirigami.Units.smallSpacing * 1.5)
    implicitWidth: size
    implicitHeight: size
    Layout.preferredWidth: size
    Layout.preferredHeight: size
    Layout.alignment: Qt.AlignVCenter

    Rectangle {
        anchors.fill: parent
        radius: width / 2
        color: Kirigami.Theme.highlightColor
    }

    HoverHandler { id: dotHover }

    Accessible.role: Accessible.Indicator
    Accessible.name: i18n.tr("Limit that applies now")

    QQC2.ToolTip.visible: dotHover.hovered
    QQC2.ToolTip.text: i18n.tr("Limit that applies now")
    QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
}
