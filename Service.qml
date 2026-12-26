import QtQuick
import Quickshell
import Quickshell.Io

// One service, shared by every bar instance and the keepLoaded panel. All
// commands use Process argv; only package operations request a terminal.
Item {
    id: root
    property var shell: null
    property var manifest: null
    readonly property string helper: decodeURIComponent(String(Qt.resolvedUrl("bin/anchae-plugin")).replace(/^file:\/\//, ""))
    property var status: ({ installKind: "none", update: {}, settings: {}, problems: [] })
    property bool loaded: false
    property bool statusFailed: false
    readonly property bool readingStatus: statusProc.running
    property bool panelOpen: false
    property bool initialCheck: false
    property string checkError: ""
    property string actionMessage: ""
    // Action that opens another window (terminal or browser). The panel is an
    // exclusive-keyboard overlay, so it stays out of the way until this clears;
    // otherwise the password prompt opens behind it and receives no keys.
    property string handoff: ""
    property bool readAfterAction: false
    signal handoffDone(bool showPanel)
    readonly property bool korean: status.language ? status.language === "ko" : Qt.locale().name.indexOf("ko") === 0
    readonly property bool checksEnabled: status.settings.checkUpdates !== false
    readonly property bool checking: checkProc.running
    readonly property bool operating: !!status.operation && (status.operation.state === "queued" || status.operation.state === "running")
    readonly property bool busy: actionProc.running || operating

    function text(ko, en) { return korean ? ko : en }
    function reload() {
        if (statusProc.running) return
        readAfterAction = !actionProc.running
        statusProc.running = true
    }
    function finishHandoff(showPanel) {
        if (!handoff) return
        // Close the panel before clearing: its visibility is bound to handoff.
        handoffDone(showPanel)
        handoff = ""
    }
    function checkNow() {
        if (loaded && status.installKind === "pacman" && !checkProc.running) {
            checkError = ""
            checkProc.running = true
        }
    }
    function run(action) {
        if (!loaded || busy) return
        actionMessage = ""
        handoff = action === "set-default" ? "" : action
        readAfterAction = false  // a read already in progress predates this action
        actionProc.command = [helper, action]
        actionProc.running = true
    }
    function openPanel() { if (shell) shell.summon("io.github.ai-dico.anchae", "{}") }

    Process {
        id: statusProc
        // Bound the read only. Never time out or repeat a package operation here.
        command: ["timeout", "-k", "2s", "8s", root.helper, "status"]
        stdout: StdioCollector { id: statusOut }
        onExited: function(code) {
            try {
                if (code !== 0) throw new Error("status failed")
                const next = JSON.parse(statusOut.text)
                if (!next || !["none", "pacman", "direct", "unknown"].includes(next.installKind)
                    || !next.settings || typeof next.settings !== "object" || Array.isArray(next.settings)
                    || !next.update || typeof next.update.available !== "boolean"
                    || typeof next.desktopFile !== "boolean" || !Array.isArray(next.problems))
                    throw new Error("invalid status")
                const previousEnabled = root.checksEnabled
                const previousKind = root.status.installKind
                root.status = next
                root.statusFailed = false
                root.loaded = true
                // Ignore a read that began before the launcher returned. A failed
                // operation keeps its own terminal open, so do not cover it.
                if (root.readAfterAction && !root.busy)
                    root.finishHandoff(!next.operation || next.operation.ok === true)
                if (root.status.installKind === "pacman" && (!root.initialCheck || previousKind !== "pacman" || (!previousEnabled && root.checksEnabled))) {
                    root.initialCheck = true
                    if (root.checksEnabled) root.checkNow()
                }
            } catch (e) {
                // Keep the last valid settings for language and transition detection only.
                root.loaded = false
                root.statusFailed = true
            }
        }
    }
    Process {
        id: checkProc
        command: [root.helper, "check"]
        stdout: StdioCollector { id: checkOut }
        onExited: function(code) {
            if (code !== 0) {
                try { root.checkError = JSON.parse(checkOut.text).message || "" } catch (e) { }
                if (!root.checkError) root.checkError = root.text("확인하지 못했습니다.", "Could not check for updates.")
            } else {
                root.checkError = ""
                if (root.checksEnabled) Quickshell.execDetached([root.helper, "notify"])
            }
            root.reload()
        }
    }
    Process {
        id: actionProc
        stdout: StdioCollector { id: actionOut }
        onExited: function(code) {
            try { root.actionMessage = JSON.parse(actionOut.text).message || "" } catch (e) { }
            if (code !== 0 && !root.actionMessage)
                root.actionMessage = root.text("작업을 마치지 못했습니다. 다시 시도해 주세요.", "The operation failed. Please try again.")
            // Nothing opened: come back with the message. The browser is open: leave.
            if (code !== 0) root.finishHandoff(true)
            else if (root.handoff === "open") root.finishHandoff(false)
            root.reload()
        }
    }
    Timer {
        interval: 21600000
        running: root.loaded && root.status.installKind === "pacman" && root.checksEnabled
        repeat: true
        onTriggered: root.checkNow()
    }
    // Also reads settings from shell.json, so disabling checks takes effect
    // without a shell restart. Fast polling follows the detached terminal.
    Timer {
        interval: root.panelOpen || root.operating ? 2000 : 30000
        running: true
        repeat: true
        onTriggered: root.reload()
    }
    Component.onCompleted: reload()
}
