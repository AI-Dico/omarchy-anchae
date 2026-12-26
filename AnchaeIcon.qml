import QtQuick

// Bundled public-edition icon, including the larger window for bar sizes.
Item {
    id: root
    width: 24
    height: 24
    property color dotColor: "white"
    property bool updateAvailable: false
    Image {
        anchors.fill: parent
        source: Qt.resolvedUrl("icons/anchae.svg")
        sourceSize.width: width
        sourceSize.height: height
    }
    Rectangle {
        visible: root.updateAvailable
        x: 18
        y: 1
        width: 6
        height: 6
        radius: 3
        color: root.dotColor
        border.color: "white"
        border.width: 1
    }
}
