pragma ComponentBehavior: Bound
import QtQuick
import qs.Commons as Commons
import qs.Ui as Ui

Ui.BarWidget {
    id: root
    moduleName: "io.github.ai-dico.anchae"
    readonly property var host: bar
    readonly property var service: host && host.shell ? host.shell.serviceFor(moduleName) : null
    implicitWidth: button.implicitWidth
    implicitHeight: button.implicitHeight

    Ui.BarIconButton {
        id: button
        anchors.fill: parent
        bar: root.bar
        tooltipText: root.service && root.service.korean ? "안채" : "Anchae"
        iconComponent: icon
        onPressed: if (root.host && root.host.shell) root.host.shell.toggle(root.moduleName, "{}")
    }
    Component {
        id: icon
        AnchaeIcon {
            updateAvailable: !!root.service && root.service.loaded && root.service.status.installKind === "pacman" && !!root.service.status.update.available
            dotColor: Commons.Color.accent
        }
    }
}
