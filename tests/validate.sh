#!/bin/bash
# Read-only host validation, with qmllint compared to the installed baseline.
set -euo pipefail
HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
OMARCHY=${OMARCHY_PATH:-/usr/share/omarchy}
if [[ -z ${OMARCHY_PATH:-} && ! -d $OMARCHY ]]; then OMARCHY=$HOME/omarchy-dev; fi
PLUGINS=${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/plugins
TMP=$(mktemp -d)
trap 'rm -rf -- "$TMP"' EXIT

scripts=("$HERE/bin/anchae-plugin" "$HERE/tests/default-browser.sh" "$HERE/tests/helper.sh" "$HERE/tests/service.sh" "$HERE/tests/validate.sh")
for script in "${scripts[@]}"; do
  bash -n "$script"
done
echo 'PASS: bash -n (helper and test runners)'
if command -v shellcheck >/dev/null; then
  shellcheck "${scripts[@]}"
  echo 'PASS: shellcheck'
else
  echo 'SKIP: shellcheck (not installed)'
fi
"$OMARCHY/bin/omarchy-plugin-validate" "$HERE"
echo 'PASS: omarchy-plugin-validate'

LINT=$(command -v qmllint || true)
[[ -n $LINT ]] || LINT=/usr/lib/qt6/bin/qmllint
[[ -x $LINT ]] || { echo 'FAIL: qmllint not found' >&2; exit 1; }
# qs is the shell's runtime namespace. Its symlink is temporary and outside
# the plugin; the validator rejects symlinks within the distributed plugin.
mkdir "$TMP/imports"
ln -s "$OMARCHY/shell" "$TMP/imports/qs"
reference=community
baseline=("$PLUGINS/io.github.ai-dico.auto-update/BarWidget.qml"
          "$PLUGINS/io.github.ai-dico.auto-update/UpdateOverlay.qml"
          "$PLUGINS/io.github.ai-dico.hwp/Service.qml")
# Clean Omarchy desktops need no other community plugins. Lint copies outside
# the shell's own qmllint configuration, like the plugin under test.
if [[ ! -f ${baseline[0]} || ! -f ${baseline[1]} || ! -f ${baseline[2]} ]]; then
  reference=builtin
  mkdir "$TMP/reference"
  cp "$OMARCHY"/shell/plugins/{menu/Menu,emojis/Emojis,bar/Bar}.qml "$TMP/reference/"
  baseline=("$TMP/reference/"*.qml)
  echo 'Using built-in Omarchy QML reference'
fi
# Quickshell's runtime-registered PanelWindow and dynamic theme objects cause
# nonzero qmllint exits in the baseline too. Compare precise warning messages,
# not just categories, and still fail on every actual syntax/type error.
"$LINT" -I "$TMP/imports" "${baseline[@]}" > "$TMP/baseline.log" 2>&1 || true
"$LINT" -I "$TMP/imports" "$HERE/AnchaeIcon.qml" "$HERE/BarWidget.qml" "$HERE/Service.qml" "$HERE/Panel.qml" > "$TMP/plugin.log" 2>&1 || true
python3 - "$TMP/baseline.log" "$TMP/plugin.log" "$reference" <<'PY'
import re,sys
def warnings(path):
    return {re.sub(r'^Warning: .*?:\d+:\d+: ', '', line.rstrip())
            for line in open(path) if line.startswith('Warning: ')}
base,plugin=map(warnings,sys.argv[1:3])
if sys.argv[3] == 'builtin':
    # Ignore only known runtime types and theme members, never missing imports.
    base = {w for w in base if w == 'Type PanelWindow is not creatable. [uncreatable-type]'
            or re.fullmatch(r'Member "(background|body|border|heading|menuFamily|scrim|text)" not found on type "QObject" \[missing-property\]', w)}
new=sorted(plugin-base)
errors=[line.rstrip() for line in open(sys.argv[2]) if re.match(r'^(Error:|.*Syntax error)',line)]
for line in new+errors: print(line)
if new or errors: sys.exit(1)
print('PASS: qmllint — 0 new warnings compared with host baseline')
PY
