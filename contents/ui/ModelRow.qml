/*
    SPDX-FileCopyrightText: 2026 Hody
    SPDX-License-Identifier: GPL-3.0-or-later
*/

import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents
import org.kde.kirigami as Kirigami

// One "name | bar | percent" row for the model breakdown card, with an optional
// subline note below so all progress bars stay aligned.
ColumnLayout {
    id: row

    property string label: ""
    property real percent: 0
    property color barColor: Kirigami.Theme.positiveTextColor
    property int barHeight: 6
    property string note: ""  // optional small text below the row, e.g. a reset countdown
    property bool active: false  // whether this limit currently binds

    spacing: 2
    Layout.fillWidth: true

    RowLayout {
        spacing: Kirigami.Units.smallSpacing
        Layout.fillWidth: true

        RowLayout {
            Layout.preferredWidth: Kirigami.Units.gridUnit * 3.5
            // A layout with a fillWidth child fills by default: keep the name column
            // at its width so the bar does not shrink to nothing.
            Layout.fillWidth: false
            spacing: Kirigami.Units.smallSpacing / 2

            PlasmaComponents.Label {
                text: row.label
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                elide: Text.ElideRight
            }

            ActiveLimitDot {
                visible: row.active
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: row.barHeight
            radius: row.barHeight / 2
            color: Qt.alpha(Kirigami.Theme.textColor, 0.15)

            Rectangle {
                width: parent.width * Math.min(row.percent / 100, 1)
                height: parent.height
                radius: row.barHeight / 2
                color: row.barColor
            }
        }

        PlasmaComponents.Label {
            text: Math.round(row.percent) + "%"
            font.bold: true
            Layout.preferredWidth: Kirigami.Units.gridUnit * 2
            horizontalAlignment: Text.AlignRight
        }
    }

    PlasmaComponents.Label {
        visible: row.note !== ""
        text: row.note
        Layout.fillWidth: true
        horizontalAlignment: Text.AlignRight
        font.pixelSize: Kirigami.Theme.smallFont.pixelSize
        opacity: 0.55
    }
}
