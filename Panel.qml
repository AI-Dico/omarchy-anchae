pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as Controls
import Quickshell
import Quickshell.Wayland
import qs.Commons as Commons
import qs.Ui as Ui

Item {
    id: root
    property var shell: null
    property var manifest: null
    property var service: null
    property bool opened: false
    property bool confirming: false
    readonly property var status: service ? service.status : ({ installKind: "none", update: {}, problems: [] })
    readonly property string kind: loaded ? status.installKind : ""
    readonly property string packageSource: loaded ? (status.settings.packageSource || "official") : ""
    onKindChanged: confirming = false
    readonly property bool loaded: !!service && service.loaded
    readonly property bool busy: !loaded || service.busy
    readonly property bool korean: service ? service.korean : Qt.locale().name.indexOf("ko") === 0

    function text(ko, en) { return korean ? ko : en }
    function open(payloadJson) {
        opened = true
        confirming = false
        if (service) { service.handoff = ""; service.panelOpen = true; service.reload() }
        takeFocus()
    }
    function takeFocus() { Qt.callLater(function() { keyArea.forceActiveFocus() }) }
    function close() { opened = false; if (service) service.panelOpen = false }
    function dismiss() { close(); if (shell) shell.hide("io.github.ai-dico.anchae") }
    function toggle() { if (panel.visible) dismiss(); else open("{}") }
    onServiceChanged: if (service) service.panelOpen = opened

    component Label: Text {
        width: parent.width
        color: Commons.Color.menu.text
        font.family: Commons.Style.font.menuFamily
        font.pixelSize: Commons.Style.font.body
        textFormat: Text.PlainText
        wrapMode: Text.WordWrap
    }
    component Action: Ui.Button {
        width: parent.width
        focusable: true
        bordered: true
        enabled: !root.busy
        foreground: Commons.Color.menu.text
        fontFamily: Commons.Style.font.menuFamily
    }

    PanelWindow {
        id: panel
        visible: root.opened && !(root.service && root.service.handoff)
        anchors { top: true; bottom: true; left: true; right: true }
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.namespace: "omarchy-anchae"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

        Rectangle { anchors.fill: parent; color: Commons.Color.menu.scrim }
        MouseArea { anchors.fill: parent; onClicked: root.dismiss() }
        Rectangle {
            id: card
            anchors.centerIn: parent
            width: Math.min(panel.width - 32, Commons.Style.space(460))
            height: Math.min(panel.height - 32, content.implicitHeight + 48)
            radius: Commons.Style.cornerRadius
            color: Commons.Color.menu.background
            border.color: Commons.Color.menu.border
            border.width: 1
            MouseArea { anchors.fill: parent; onClicked: {} }
            Item {
                id: keyArea
                anchors.fill: parent
                focus: true
                Keys.onEscapePressed: root.dismiss()
            }
            Flickable {
                anchors.fill: parent
                anchors.margins: 24
                contentWidth: width
                contentHeight: content.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                Controls.ScrollBar.vertical: Controls.ScrollBar { policy: Controls.ScrollBar.AsNeeded }
                Column {
                    id: content
                    width: parent.width
                    spacing: 12
                    Label {
                        text: root.text("안채", "Anchae")
                        font.pixelSize: Commons.Style.font.heading
                    }
                    Label {
                        visible: !root.loaded
                        text: root.service && root.service.statusFailed
                            ? root.text("설치 상태를 확인하지 못했습니다. 자동으로 다시 확인합니다.", "Could not read installation status. Retrying automatically.")
                            : root.text("설치 정보를 읽는 중입니다…", "Reading installation status…")
                    }
                    Action {
                        visible: !root.loaded && !!root.service && root.service.statusFailed
                        enabled: !!root.service && !root.service.readingStatus
                        text: root.text("지금 다시 확인", "Retry now")
                        onClicked: root.service.reload()
                    }
                    Label {
                        visible: root.loaded && root.kind === "none"
                        text: root.text("WebMCP 에이전트 브라우저", "A WebMCP agent browser")
                    }
                    Label {
                        visible: root.kind === "none" || root.kind === "pacman"
                        text: root.packageSource === "local"
                            ? root.text("패키지 출처 · 선택한 폴더에서 가장 최근에 수정한 파일", "Package source · Most recently modified file in the selected folder")
                            : root.packageSource === "official" ? root.text("패키지 출처 · 안채 공식 서버(서명 확인)", "Package source · Official Anchae server (signed)")
                            : root.text("바 설정에서 패키지 출처를 선택해 주세요.", "Choose a package source in the bar settings.")
                    }
                    Action {
                        visible: root.loaded && root.kind === "none"
                        text: root.text("안채 설치", "Install Anchae")
                        selected: true
                        fontSize: Commons.Style.font.heading
                        verticalPadding: 18
                        onClicked: root.service.run("install")
                    }
                    Label {
                        visible: root.loaded && root.kind === "none"
                        text: root.text("설치 중 암호를 요청할 수 있습니다.", "You may be asked for a password during installation.")
                    }
                    Label {
                        visible: root.loaded && root.kind !== "none"
                        text: (root.status.version || root.text("버전 알 수 없음", "Unknown version"))
                            + (root.status.build !== null ? " (BUILD " + root.status.build + ")" : "")
                    }
                    Label {
                        visible: root.kind === "direct"
                        text: root.text("직접 설치한 안채입니다.\n새 판은 앱의 업데이터로 설치해 주세요.", "This is a direct install.\nUse the app updater for new versions.")
                    }
                    Label {
                        visible: root.kind === "unknown"
                        text: root.text("설치 상태를 확인할 수 없습니다.\n패키지와 설치 표시를 확인해 주세요.", "Installation ownership is unclear.\nCheck the package and install marker.")
                    }
                    Action {
                        visible: root.loaded && root.kind !== "none"
                        text: root.text("열기", "Open")
                        onClicked: root.service.run("open")
                    }
                    Action {
                        visible: root.loaded && root.kind !== "none"
                        text: root.status.defaultBrowser === true ? root.text("✓ 기본 브라우저", "✓ Default browser") : root.text("기본 브라우저로 지정", "Set as default browser")
                        enabled: !root.busy && root.status.desktopFile && root.status.defaultBrowser !== true
                        onClicked: root.service.run("set-default")
                    }
                    Label {
                        visible: root.kind === "pacman"
                        text: root.service && root.service.checking ? root.text("새 판을 확인하는 중입니다…", "Checking for updates…")
                            : root.service && root.service.checkError ? root.text("확인하지 못했습니다", "Could not check for updates")
                            : root.status.update.available ? root.text("새 판 ", "New version ") + root.status.update.version + " (BUILD " + root.status.update.build + ")"
                            : root.status.update.checkedAt ? root.text("최신입니다", "Up to date")
                            : root.text("아직 확인하지 않았습니다", "Updates have not been checked yet")
                    }
                    Action {
                        visible: root.kind === "pacman" && !!root.status.update.available && !(root.service && root.service.checkError)
                        text: root.text("업데이트", "Update")
                        onClicked: root.service.run("update")
                    }
                    Action {
                        visible: root.kind === "pacman"
                        text: root.service && root.service.checkError ? root.text("다시 확인", "Retry check") : root.text("새 판 확인", "Check for updates")
                        enabled: !root.busy && !(root.service && root.service.checking)
                        onClicked: root.service.checkNow()
                    }
                    Label {
                        visible: root.kind === "pacman" && !!root.service && !!root.service.checkError
                        text: root.service ? root.service.checkError : ""
                    }
                    Label {
                        visible: root.busy && root.loaded
                        text: root.text("패키지 작업을 기다리는 중입니다…", "Waiting for the package operation…")
                    }
                    Label {
                        visible: !!root.service && !!root.service.actionMessage
                        text: root.service ? root.service.actionMessage : ""
                    }
                    Label {
                        visible: root.loaded && !!root.status.operation && root.status.operation.state === "done"
                        text: root.status.operation && root.status.operation.ok
                            ? root.status.operation.message
                            : root.text("작업을 마치지 못했습니다. 다시 시도해 주세요.", "The operation failed. Please try again.")
                    }
                    Label {
                        visible: root.loaded && (root.status.problems || []).length > 0
                        text: (root.status.problems || []).join("\n")
                    }
                    Action {
                        visible: root.kind === "pacman" && !root.confirming
                        text: root.text("제거", "Remove")
                        onClicked: root.confirming = true
                    }
                    Label {
                        visible: root.kind === "pacman" && root.confirming
                        text: root.text("안채를 제거할까요?\n프로필은 설정 폴더의 DcodeLabs 아래\nAnchae 및 AnchaeProfiles에 남습니다.", "Remove Anchae?\nProfiles in your config folder under\nDcodeLabs/Anchae and AnchaeProfiles are kept.")
                    }
                    Action {
                        visible: root.kind === "pacman" && root.confirming
                        text: root.text("제거 확인", "Confirm removal")
                        onClicked: { root.confirming = false; root.service.run("uninstall") }
                    }
                    Action {
                        visible: root.confirming
                        text: root.text("취소", "Cancel")
                        onClicked: root.confirming = false
                    }
                    Action {
                        text: root.text("닫기", "Close")
                        enabled: true
                        onClicked: root.dismiss()
                    }
                }
            }
        }
    }
    Connections {
        target: root.service
        function onHandoffDone(showPanel) {
            if (!root.opened) return
            if (showPanel) root.takeFocus(); else root.dismiss()
        }
    }
}
