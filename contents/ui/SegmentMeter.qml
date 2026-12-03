import QtQuick
import org.kde.plasma.components as PlasmaComponents
import org.kde.kirigami as Kirigami

// Five-segment gauge with the number beside it (the "segments" panel style).
// Each segment stands for 20%; any usage inside a step lights that segment, so
// 1% already shows one lit segment and only 0% shows none.
Row {
    id: meter

    property real percent: 0
    property color litColor: Kirigami.Theme.positiveTextColor
    property int segmentWidth: 4
    property int segmentHeight: 12
    property int fontSize: Kirigami.Theme.defaultFont.pixelSize

    readonly property int segments: 5
    readonly property int litCount: Math.max(0, Math.min(segments, Math.ceil(percent / (100 / segments))))

    spacing: Math.max(3, segmentWidth)

    Row {
        anchors.verticalCenter: parent.verticalCenter
        spacing: Math.max(1, Math.round(meter.segmentWidth / 2))

        Repeater {
            model: meter.segments

            Rectangle {
                width: meter.segmentWidth
                height: meter.segmentHeight
                radius: Math.min(2, width / 2)
                color: index < meter.litCount ? meter.litColor : Kirigami.Theme.textColor
                opacity: index < meter.litCount ? 1.0 : 0.2
            }
        }
    }

    PlasmaComponents.Label {
        anchors.verticalCenter: parent.verticalCenter
        text: Math.round(meter.percent)
        font.pixelSize: meter.fontSize
        font.bold: true
    }
}
