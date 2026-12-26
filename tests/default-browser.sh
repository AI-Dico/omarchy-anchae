#!/bin/bash
# Exercise xdg-utils' generic backend in an empty home. No desktop or app launch.
set -euo pipefail
HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
HELPER=$HERE/bin/anchae-plugin
TMP=$(mktemp -d /tmp/anchae-xdg.XXXXXXXX)
trap 'rm -rf -- "$TMP"' EXIT
APPS=$TMP/share/applications
mkdir -p "$APPS" "$TMP"/{home,etc,config,cache,data,root,run}
# Avoid a host pacman query. Only the desktop entry is under test.
touch "$TMP/root/.install-files"
cat > "$APPS/other.desktop" <<'ENTRY'
[Desktop Entry]
Name=Other
Type=Application
Exec=/usr/bin/true %U
MimeType=text/html;x-scheme-handler/http;x-scheme-handler/https;
ENTRY
if (( $# == 0 )); then
  sed 's/Name=Other/Name=Anchae/' "$APPS/other.desktop" > "$APPS/anchae.desktop"
else
  [[ $# == 1 && -f $1 ]]
  cp -- "$1" "$APPS/anchae.desktop"
  grep -Fxq 'Exec=/opt/anchae/anchae %U' "$APPS/anchae.desktop"
  for scheme in http https; do
    grep -E "^MimeType=" "$APPS/anchae.desktop" | cut -d= -f2- | tr ';' '\n' | grep -Fx "x-scheme-handler/$scheme"
  done
fi

isolated() {
  env -i PATH=/usr/bin:/bin LC_ALL=C.UTF-8 HOME="$TMP/home" XDG_CURRENT_DESKTOP=X-Generic \
    XDG_CONFIG_HOME="$TMP/config" XDG_CONFIG_DIRS="$TMP/etc" XDG_DATA_HOME="$TMP/data" \
    XDG_DATA_DIRS="$TMP/share" XDG_CACHE_HOME="$TMP/cache" XDG_RUNTIME_DIR="$TMP/run" \
    ANCHAE_PLUGIN_TEST=1 ANCHAE_PLUGIN_ROOT="$TMP/root" ANCHAE_PLUGIN_DESKTOP_DIR="$APPS" "$@"
}
check_status() {
  isolated "$HELPER" status | jq -e --argjson expected "$1" \
    '.desktopFile and .defaultBrowser == $expected' >/dev/null || {
      echo "FAIL: expected defaultBrowser=$1 ($2)" >&2
      exit 1
    }
}
isolated desktop-file-validate "$APPS/anchae.desktop"
isolated xdg-settings set default-web-browser other.desktop
check_status false 'before selection'
isolated "$HELPER" set-default | jq -e '.ok and .defaultBrowser' >/dev/null
check_status true 'selected'
isolated xdg-mime default other.desktop x-scheme-handler/https
[[ $(isolated xdg-settings get default-web-browser) == anchae.desktop ]]
[[ $(isolated xdg-mime query default x-scheme-handler/http) == anchae.desktop ]]
[[ $(isolated xdg-mime query default x-scheme-handler/https) == other.desktop ]]
cp "$TMP/config/mimeapps.list" "$TMP/split"
check_status false 'only HTTP selects Anchae'
cmp "$TMP/split" "$TMP/config/mimeapps.list"
isolated "$HELPER" set-default | jq -e '.ok and .defaultBrowser' >/dev/null
[[ $(isolated xdg-mime query default x-scheme-handler/https) == anchae.desktop ]]
check_status true 'reselected'

# Omarchy routes links on Hyprland through its own entry, which hands them to the
# browser in mimeapps.list. Use the real resolver when this host has it.
mkdir "$TMP/bin"
if ! command -v omarchy-cmd-default-browser >/dev/null; then
  printf '%s\n' '#!/bin/bash' 'env -u BROWSER XDG_CURRENT_DESKTOP= xdg-settings get default-web-browser' > "$TMP/bin/omarchy-cmd-default-browser"
  chmod +x "$TMP/bin/omarchy-cmd-default-browser"
fi
sed -e 's/Name=Other/Name=Browser/' "$APPS/other.desktop" > "$APPS/omarchy-browser.desktop"
# The real resolver skips entries whose command is not installed.
sed -i 's|^Exec=.*|Exec=/usr/bin/true %U|' "$APPS/anchae.desktop"
routed() { isolated env PATH="$TMP/bin:/usr/bin:/bin" XDG_CURRENT_DESKTOP=Hyprland "$@"; }
routed_status() {
  routed "$HELPER" status | jq -e --argjson expected "$1" '.defaultBrowser == $expected' >/dev/null || {
    echo "FAIL: expected defaultBrowser=$1 ($2)" >&2
    exit 1
  }
}
printf '%s\n' '[Default Applications]' 'x-scheme-handler/http=omarchy-browser.desktop' \
  'x-scheme-handler/https=omarchy-browser.desktop' > "$TMP/config/hyprland-mimeapps.list"
cp "$TMP/config/hyprland-mimeapps.list" "$TMP/routing"
[[ $(routed xdg-mime query default x-scheme-handler/https) == omarchy-browser.desktop ]]
routed_status true 'links are routed to Anchae'
isolated xdg-settings set default-web-browser other.desktop
routed_status false 'links are routed to another browser'
routed "$HELPER" set-default | jq -e '.ok and .defaultBrowser' >/dev/null
routed_status true 'selected behind the routing entry'
for scheme in http https; do
  [[ $(isolated xdg-mime query default "x-scheme-handler/$scheme") == anchae.desktop ]]
done
cmp "$TMP/routing" "$TMP/config/hyprland-mimeapps.list"
echo 'PASS: generic XDG selection, split handlers, read-only status, reselection and Omarchy link routing'
