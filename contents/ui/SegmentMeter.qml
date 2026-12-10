pragma ComponentBehavior: Bound

import QtQuick
import org.kde.plasma.components as PlasmaComponents
import org.kde.kirigami as Kirigami

// Five-segment gauge with the number beside it (the "segments" panel style),
// or under it when stacked. Each segment stands for 20%; any usage inside a
// step lights that segment, so 1% already shows one lit segment and only a
// number of 0 shows none.
Grid {
    id: meter

    property real percent: 0
    property color litColor: Kirigami.Theme.positiveTextColor
    property color numberColor: Kirigami.Theme.textColor
    property int segmentWidth: 4
    property int segmentHeight: 12
    property int fontSize: Kirigami.Theme.defaultFont.pixelSize
    property bool stacked: false
    property string numberText: ""   // shown instead of the number when set
    property string label: ""        // small caption before the gauge, above it when stacked
    property int labelSize: Kirigami.Theme.smallFont.pixelSize

    readonly property int segments: 5
    readonly property int shownPercent: Math.round(percent)
    // From the number shown, so the gauge and the number always agree
    readonly property int litCount: Math.max(0, Math.min(segments, Math.ceil(shownPercent / (100 / segments))))

    columns: stacked ? 1 : (label !== "" ? 3 : 2)
    columnSpacing: Math.max(3, segmentWidth)
    rowSpacing: 1
    horizontalItemAlignment: Grid.AlignHCenter
    verticalItemAlignment: Grid.AlignVCenter

    PlasmaComponents.Label {
        visible: meter.label !== ""
        text: meter.label
        font.pixelSize: meter.labelSize
        font.bold: true
        opacity: 0.7
    }

    Row {
        spacing: Math.max(1, Math.round(meter.segmentWidth / 2))

        Repeater {
            model: meter.segments

            Rectangle {
                required property int index

                width: meter.segmentWidth
                height: meter.segmentHeight
                radius: Math.min(2, width / 2)
                color: index < meter.litCount ? meter.litColor : Kirigami.Theme.textColor
                opacity: index < meter.litCount ? 1.0 : 0.2
            }
        }
    }

    PlasmaComponents.Label {
        text: meter.numberText !== "" ? meter.numberText : meter.shownPercent
        font.pixelSize: meter.fontSize
        font.bold: true
        color: meter.numberColor
    }
}
