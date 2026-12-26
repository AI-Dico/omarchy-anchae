#!/usr/bin/env bash
# Test the real Quickshell Service with a synthetic helper and no windows.
set -euo pipefail
ulimit -c 0
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/runtime"
chmod 700 "$tmp/runtime"
plugin=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
cp "$plugin/Service.qml" "$tmp"
cat >"$tmp/bin/anchae-plugin" <<'HELPER'
#!/usr/bin/env bash
set -eu
cd -- "$(dirname -- "$0")/.."
echo "$1" >> calls
[[ $1 == status ]] || exit 9
case $(wc -l < calls) in
  1|3|5|7) echo '{"installKind":"pacman","settings":{"checkUpdates":false},"update":{"available":true},"desktopFile":true,"problems":[]}' ;;
  2) echo '{"installKind":"pacman"}' ;;
  4) echo 'broken' ;;
  6) exit 2 ;;
  8) sleep 30 ;;
  9) echo '{"installKind":"direct","settings":{},"update":{"available":false},"desktopFile":true,"problems":[]}' ;;
  *) exit 10 ;;
esac
HELPER
chmod +x "$tmp/bin/anchae-plugin"
cat >"$tmp/shell.qml" <<'QML'
import QtQuick
import Quickshell
ShellRoot {
    Service { id: service }
    Timer {
        property int step: 0
        interval: 150
        repeat: true
        running: true
        onTriggered: {
            if (service.readingStatus || (step === 8 && service.statusFailed)) return
            ++step
            const valid = step % 2 === 1
            console.log("read", step, service.loaded, service.statusFailed, service.status.installKind)
            if (service.loaded !== valid || service.statusFailed === valid) { Qt.quit(); return }
            if (step === 9) {
                if (service.status.installKind === "direct") console.log("PASS: automatic recovery after timeout")
                Qt.quit()
                return
            }
            if (!valid) { service.run("update"); service.checkNow() }
            // Let the panel's timer make the final read with no manual retry.
            if (step === 8) service.panelOpen = true
            else service.reload()
        }
    }
}
QML
export HOME="$tmp" XDG_RUNTIME_DIR="$tmp/runtime" XDG_CONFIG_HOME="$tmp" XDG_CACHE_HOME="$tmp/cache" QT_QPA_PLATFORM=offscreen
unset DISPLAY WAYLAND_DISPLAY HYPRLAND_INSTANCE_SIGNATURE DBUS_SESSION_BUS_ADDRESS
timeout -k 2s 25s quickshell --no-color -p "$tmp/shell.qml" 2>&1 | tee "$tmp/qt.log"
grep -q 'PASS: automatic recovery after timeout' "$tmp/qt.log"
[[ $(wc -l <"$tmp/calls") == 9 && $(grep -c '^status$' "$tmp/calls") == 9 ]]
echo 'PASS: 9 status calls only'

# The panel gives way to the terminal or browser an action opens. It must not
# return on a status read that began before the action, and must already be
# closed when the hand-off is cleared.
mkdir -p "$tmp/handoff/bin"
cp "$plugin/Service.qml" "$tmp/handoff"
cat >"$tmp/handoff/bin/anchae-plugin" <<'HELPER'
#!/usr/bin/env bash
set -eu
cd -- "$(dirname -- "$0")/.."
echo "$1" >> calls
case $1 in
  status)
    operation=$(cat operation 2>/dev/null || echo null)
    # The second read starts before the first install and outlives its launcher.
    [[ $(grep -c '^status$' calls) != 2 ]] || sleep 1
    printf '{"installKind":"none","settings":{},"update":{"available":false},"desktopFile":true,"problems":[],"operation":%s}\n' "$operation" ;;
  install|uninstall)
    [[ $1 == install ]] && ok=true || ok=false
    sleep .3
    echo '{"state":"running","ok":null}' > operation
    (sleep 1.5; echo "{\"state\":\"done\",\"ok\":$ok}" > operation.new; mv operation.new operation) >/dev/null 2>&1 &
    echo '{"ok":true}' ;;
  open) echo '{"ok":true}' ;;
esac
HELPER
chmod +x "$tmp/handoff/bin/anchae-plugin"
cat >"$tmp/handoff/shell.qml" <<'QML'
import QtQuick
import Quickshell
ShellRoot {
    id: root
    property int step: 0
    readonly property var actions: ["install", "uninstall", "open"]
    Service {
        id: service
        panelOpen: true
        onHandoffDone: function(showPanel) {
            const operation = service.status.operation ? service.status.operation.state : "none"
            console.log("handoff", root.actions[root.step - 1], showPanel, operation, service.handoff !== "")
        }
    }
    Timer {
        interval: 100
        repeat: true
        running: true
        onTriggered: {
            if (!service.loaded || service.busy || service.handoff) return
            if (root.step === root.actions.length) { Qt.quit(); return }
            if (root.step === 0) service.reload()
            else if (service.readingStatus) return
            service.run(root.actions[root.step++])
        }
    }
}
QML
timeout -k 2s 25s quickshell --no-color -p "$tmp/handoff/shell.qml" 2>&1 | tee "$tmp/handoff.log"
[[ $(grep -o 'handoff [a-z]* .*' "$tmp/handoff.log") == 'handoff install true done true
handoff uninstall false done true
handoff open false done true' ]]
echo 'PASS: panel hand-off waits for the action and closes before it clears'
