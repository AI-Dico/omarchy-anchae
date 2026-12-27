#!/bin/bash
# Hermetic tests: every desktop/package/network/launch command is a fake.
set -euo pipefail
HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
HELPER=$HERE/bin/anchae-plugin
SANDBOX=$(mktemp -d)
trap 'rm -rf -- "$SANDBOX"' EXIT
export HOME=$SANDBOX/home XDG_CONFIG_HOME=$SANDBOX/config XDG_CACHE_HOME=$SANDBOX/cache XDG_RUNTIME_DIR=$SANDBOX/runtime
export XDG_DATA_HOME=$SANDBOX/data
export STATE=$SANDBOX/state FIXTURES=$SANDBOX/fixtures
export ANCHAE_PLUGIN_TEST=1 ANCHAE_PLUGIN_ROOT=$SANDBOX/opt/anchae ANCHAE_PLUGIN_DESKTOP_DIR=$SANDBOX/applications
export ANCHAE_PLUGIN_ORIGIN=https://fixture.invalid ANCHAE_PLUGIN_PUBKEYS_FILE=$SANDBOX/pubkeys.json
export LANG=C LC_ALL=C
mkdir -p "$HOME" "$XDG_CONFIG_HOME/omarchy" "$XDG_RUNTIME_DIR" "$STATE" "$FIXTURES" "$SANDBOX/fakebin" "$ANCHAE_PLUGIN_DESKTOP_DIR"

cat > "$SANDBOX/fakebin/fake" <<'FAKE'
#!/bin/bash
set -euo pipefail
tool=${0##*/}
python3 -c 'import json,sys; print(json.dumps(sys.argv[1:]))' "$tool" "$@" >> "$STATE/calls"
case $tool in
  pacman)
    if [[ ${1:-} == -Q ]]; then
      [[ -f $STATE/installed ]] || exit 1
      echo 'anchae-bin 1.0.0-1'
    else [[ ! -f $STATE/package-fail ]]; fi
    ;;
  xdg-settings)
    if [[ $1 == get ]]; then
      [[ ! -f $STATE/default-get-fail ]] || exit 1
      cat "$STATE/default"
    elif [[ ! -f $STATE/default-fail ]]; then echo "$3" > "$STATE/default"; fi
    ;;
  xdg-mime)
    if [[ $1 == query ]]; then
      cat "$STATE/mime-${3##*/}" 2>/dev/null || true
      [[ ! -f $STATE/query-fail-${3##*/} ]] || exit 1
    elif [[ ! -f $STATE/mime-fail ]]; then echo "$2" > "$STATE/mime-${3##*/}"; fi
    ;;
  curl)
    [[ ! -f $STATE/network-fail ]] || exit 22
    dest='' url=''
    while (( $# )); do
      case $1 in
        -o) dest=$2; shift 2 ;;
        https://*) url=$1; shift ;;
        *) shift ;;
      esac
    done
    printf '%s\n' "$url" >> "$STATE/urls"
    cp -- "$FIXTURES/${url##*/}" "$dest"
    ;;
  omarchy-launch-floating-terminal)
    [[ ! -f $STATE/terminal-fail ]] || exit 1
    [[ $# == 1 ]] || exit 99
    printf '%s' "$1" > "$STATE/terminal-command"
    ps -o sid= -p $$ | tr -d ' ' > "$STATE/terminal-sid"
    printf '%s' "$$" > "$STATE/terminal-pid"
    # A slow window manager: the terminal takes longer than the 2 s probe to open.
    [[ ! -f $STATE/terminal-slow ]] || sleep 4
    # Like the real launcher: run the command and block until it exits.
    [[ ! -f $STATE/terminal-blocking ]] || exec bash -c "$1" </dev/null
    ;;
  omarchy-launch-floating-terminal-with-presentation) exit 99 ;;
  uwsm-app)
    [[ ! -f $STATE/terminal-fail ]] || exit 1
    [[ $# == 8 && ${*:1:7} == '-- xdg-terminal-exec --app-id=org.omarchy.terminal --title=Omarchy -e bash -c' ]] || exit 99
    printf '%s' "${@: -1}" > "$STATE/terminal-command"
    # uwsm-app runs systemd-run --scope in the foreground: blocks, returns the terminal's code.
    [[ ! -f $STATE/terminal-blocking ]] || exec bash -c "${@: -1}" </dev/null
    ;;
  sudo) [[ $1 != -v ]] || exit 0; "$@" ;;
  makepkg)
    [[ $1 == -D && $2 == "$PKGDEST" && $2 == "$SRCDEST" && $2 == "$BUILDDIR" && -z ${ANCHAE_BIN_LOCAL:-} ]] || exit 99
    [[ $3 == --nosign && $PKGEXT == .pkg.tar.zst && $2 == "$(realpath -- "$2")" ]] || exit 99
    version=$(sed -n 's/^_version=//p' "$2/PKGBUILD") build=$(sed -n 's/^_build=//p' "$2/PKGBUILD")
    package=$2/anchae-bin-$version.$build-1-x86_64.pkg.tar.zst
    [[ $4 != --packagelist ]] || { echo "$package"; exit 0; }
    [[ ! -f $STATE/build-fail ]] || exit 1
    [[ -f $2/anchae-bin.install ]] || exit 99
    cp -- "$2/PKGBUILD" "$STATE/PKGBUILD"
    # The helper must have placed the checked archive where makepkg looks for it.
    [[ -s $2/anchae-$version-$build-linux-x64.tar.xz ]] || exit 99
    touch "$package"
    ;;
  setsid)
    [[ ! -f $STATE/setsid-fail ]] || exit 1
    while [[ ${1:-} == -f || ${1:-} == -w ]]; do shift; done
    # setsid-real: use the real setsid so session detachment is observable.
    [[ ! -f $STATE/setsid-real ]] || exec /usr/bin/setsid "$@"
    "$@"
    ;;
  gtk-launch) [[ ! -f $STATE/gtk-fail ]] ;;
  anchae) [[ ! -f $STATE/app-fail ]] ;;
  omarchy-shell) : ;;
  notify-send)
    [[ ! -f $STATE/notify-fail ]] || exit 1
    printf '42\ndefault\n'
    ;;
  *) echo "Unexpected fake: $tool" >&2; exit 99 ;;
esac
FAKE
chmod +x "$SANDBOX/fakebin/fake"
for name in pacman xdg-settings xdg-mime curl omarchy-launch-floating-terminal omarchy-launch-floating-terminal-with-presentation uwsm-app sudo makepkg setsid gtk-launch omarchy-shell notify-send; do
  # Symlinks exist only inside the temporary fixture, never in the plugin.
  ln -s fake "$SANDBOX/fakebin/$name"
done
export PATH=$SANDBOX/fakebin:$PATH

count=0
ok() { count=$((count + 1)); printf 'ok %d - %s\n' "$count" "$*"; }
assert_json() {
  [[ $(jq -c . <<<"$1" | wc -l) == 1 ]] || { echo "FAIL: expected exactly one JSON value; got $1" >&2; exit 1; }
  jq -e "$2" <<<"$1" >/dev/null || { echo "FAIL: $2; got $1" >&2; exit 1; }
}
assert_call() {
  python3 - "$STATE/calls" "$@" <<'PY'
import json,sys
calls=[json.loads(x) for x in open(sys.argv[1])]
assert sys.argv[2:] in calls, (sys.argv[2:], calls)
PY
}
assert_absent() {
  # Only "no matches" proves absence. A missing log or failed reader must fail.
  local status=0
  rg -q -- "$1" "$2" || status=$?
  [[ $status == 1 ]] || { echo "FAIL: expected no $1 in $2 (rg status $status)" >&2; exit 1; }
}
terminal_worker() {
  # Record reads so a success cannot accidentally pass with a hidden key prompt
  # merely because the test's stdin is already at EOF.
  bash -c 'read() { printf "%s\n" "$*" >> "$STATE/reads"; builtin read "$@"; }; eval "$1"' bash "$(cat "$STATE/terminal-command")"
}
expect_fail() {
  local result
  if result=$("$@" 2>"$STATE/error"); then echo "FAIL: command unexpectedly succeeded: $*" >&2; exit 1; fi
  assert_json "$result" '.ok == false and (.message|length)>0'
}
settings() {
  jq -n --argjson settings "$1" '{bar:{layout:{right:[($settings + {id:"io.github.ai-dico.anchae"})]}}}' > "$XDG_CONFIG_HOME/omarchy/shell.json"
}
reset() {
  rm -rf -- "$ANCHAE_PLUGIN_ROOT" "$XDG_CACHE_HOME" "$XDG_RUNTIME_DIR/anchae-plugin"
  rm -f -- "${STATE:?}"/* "$ANCHAE_PLUGIN_DESKTOP_DIR/anchae.desktop"
  : > "$STATE/calls"
  echo other.desktop > "$STATE/default"
  settings '{}'
}
installed() {
  mkdir -p "$ANCHAE_PLUGIN_ROOT"
  touch "$STATE/installed" "$ANCHAE_PLUGIN_DESKTOP_DIR/anchae.desktop"
  echo pacman > "$ANCHAE_PLUGIN_ROOT/.install-kind"
  echo '1.0.0+10' > "$ANCHAE_PLUGIN_ROOT/app-build-version.txt"
}
sign_fixture() {
  openssl dgst -sha256 -sign "$SANDBOX/key.pem" -out "$SANDBOX/sig.der" "$FIXTURES/release.json"
  python3 - "$SANDBOX/sig.der" "$FIXTURES/release.json.sig" <<'PY'
import json,sys
d=open(sys.argv[1],"rb").read()
assert d[0]==48 and d[2]==2
n=d[3]; r=int.from_bytes(d[4:4+n],"big"); i=4+n
assert d[i]==2
s=int.from_bytes(d[i+2:i+2+d[i+1]],"big")
json.dump({"keyId":"0123456789abcdef","sig":f"{r:064x}{s:064x}"},open(sys.argv[2],"w"))
PY
}
fixture() {
  local build=${1:-11} schema=${2:-1} expires=${3:-2099-01-01T00:00:00Z} archive
  archive=$FIXTURES/anchae-1.0.1-$build-linux-x64.tar.xz
  head -c 200000 /dev/zero | xz > "$archive"
  jq -n --arg sha "$(sha256sum "$archive" | cut -d' ' -f1)" --argjson size "$(wc -c < "$archive")" --argjson build "$build" --argjson schema "$schema" --arg expires "$expires" \
    '{schema:$schema,issued:"2026-01-01T00:00:00Z",expires:$expires,entries:[
      {product:"anchae",channel:"stable",os:"linux",arch:"x64",variant:"app",version:"1.0.1",build:$build,
       released:"2026-01-01T00:00:00Z",path:("anchae/stable/linux/x64/app/anchae-1.0.1-\($build)-linux-x64.tar.xz"),size:$size,
       sha256:$sha,rolloutPercent:100,withdrawn:false,notes:"Fixture"}]}' > "$FIXTURES/release.json"
  sign_fixture
}
cache_unchanged() {
  expect_fail "$HELPER" check
  cmp "$XDG_CACHE_HOME/anchae-plugin/update.json" "$SANDBOX/good-cache"
}

openssl ecparam -name prime256v1 -genkey -noout -out "$SANDBOX/key.pem" 2>/dev/null
openssl pkey -in "$SANDBOX/key.pem" -pubout -outform DER -out "$SANDBOX/pub.der" 2>/dev/null
jq -n --arg key "$(openssl base64 -A -in "$SANDBOX/pub.der")" '{"0123456789abcdef":$key}' > "$ANCHAE_PLUGIN_PUBKEYS_FILE"

reset
assert_json "$("$HELPER" status)" '.installKind=="none" and .version=="" and .build==null and .defaultBrowser==false and .desktopFile==false and .update.available==false'
assert_absent '"curl"' "$STATE/calls"
ok 'status none; no network'
mkdir -p "$XDG_DATA_HOME/applications"
touch "$XDG_DATA_HOME/applications/anchae.desktop"
assert_json "$("$HELPER" status)" '.installKind=="none" and .desktopFile==true'
rm "$XDG_DATA_HOME/applications/anchae.desktop"
ok 'per-user desktop entry alone does not count as an installation'
installed
assert_json "$("$HELPER" status)" '.installKind=="pacman" and .version=="1.0.0" and .build==10 and .desktopFile==true and .problems==[]'
ok 'status pacman requires package and marker'
echo other > "$ANCHAE_PLUGIN_ROOT/.install-kind"
assert_json "$("$HELPER" status)" '.installKind=="unknown" and (.problems|length)>0'
ok 'status unknown for marker mismatch'
rm "$STATE/installed"
assert_json "$("$HELPER" status)" '.installKind=="unknown"'
ok 'status unknown for unmanaged directory'
touch "$ANCHAE_PLUGIN_ROOT/.install-files"
assert_json "$("$HELPER" status)" '.installKind=="direct"'
ok 'status direct from official installer inventory'
touch "$STATE/installed"
echo pacman > "$ANCHAE_PLUGIN_ROOT/.install-kind"
assert_json "$("$HELPER" status)" '.installKind=="direct"'
ok 'direct inventory wins over conflicting pacman ownership'
for action in install update uninstall; do expect_fail "$HELPER" "$action"; done
[[ ! -e $STATE/terminal-command ]] || { echo "FAIL: terminal unexpectedly requested" >&2; exit 1; }
ok 'direct install refuses install/update/uninstall before any terminal'
reset; installed
echo anchae.desktop > "$STATE/default"
echo anchae.desktop > "$STATE/mime-http"
echo anchae.desktop > "$STATE/mime-https"
assert_json "$("$HELPER" status)" '.defaultBrowser==true'
for scheme in http https; do
  echo other.desktop > "$STATE/mime-$scheme"
  assert_json "$("$HELPER" status)" '.defaultBrowser==false'
  : > "$STATE/mime-$scheme"
  assert_json "$("$HELPER" status)" '.defaultBrowser==false'
  echo anchae.desktop > "$STATE/mime-$scheme"
  touch "$STATE/query-fail-$scheme"
  assert_json "$("$HELPER" status)" '.defaultBrowser==null'
  rm "$STATE/query-fail-$scheme"
done
ok 'split or empty URL handlers are not default; a failed query is unknown even with output'
touch "$STATE/default-get-fail"
assert_json "$("$HELPER" status)" '.defaultBrowser==null'
ok 'default-browser true and query failure null'
rm "$STATE/default-get-fail"
echo malformed > "$ANCHAE_PLUGIN_ROOT/app-build-version.txt"
assert_json "$("$HELPER" status)" '.build==null and (.problems|length)>0'
echo '1.0.0+10' > "$ANCHAE_PLUGIN_ROOT/app-build-version.txt"
ok 'malformed installed BUILD is unknown'
mkdir -p "$XDG_CACHE_HOME/anchae-plugin"
cache="$XDG_CACHE_HOME/anchae-plugin/update.json"
echo '{"build":12,"version":"1.0.1","checkedAt":"2000-01-01T00:00:00Z","expires":"2000-01-02T00:00:00Z"}' > "$cache"
assert_json "$("$HELPER" status)" '.update.available==false and .update.checkedAt==null'
ok 'expired cache cannot be displayed as up to date'
echo '{"build":12,"version":"1.0.1","checkedAt":"2026-01-01T00:00:00Z","expires":"2099-01-02T00:00:00Z"}' > "$cache"
echo malformed > "$ANCHAE_PLUGIN_ROOT/app-build-version.txt"
assert_json "$("$HELPER" status)" '.update.available==false and .update.checkedAt==null'
echo '1.0.0+10' > "$ANCHAE_PLUGIN_ROOT/app-build-version.txt"
assert_json "$("$HELPER" status)" '.update.available==true and .update.checkedAt!=null'
rm "$cache"
ok 'unknown installed version cannot be reported current; restored version reuses a valid cache'

fixture
assert_json "$("$HELPER" check)" '.available==true and .build==11 and .version=="1.0.1" and (.checkedAt|length)>0'
assert_call curl -fsSL --proto =https --proto-redir =https --tlsv1.2 --connect-timeout 10 --max-time 30 --retry 2 --max-filesize 262144 -o "$(python3 -c 'import json,os; c=[json.loads(x) for x in open(os.environ["STATE"]+"/calls")]; print(next(x[x.index("-o")+1] for x in c if x[0]=="curl"))')" https://fixture.invalid/anchae/stable/release.json
ok 'valid pinned P-256 signature, official URL layout, timeouts and size cap'
cp "$XDG_CACHE_HOME/anchae-plugin/update.json" "$SANDBOX/good-cache"
printf ' ' >> "$FIXTURES/release.json"
cache_unchanged
ok 'bad signature leaves cache unchanged'
fixture 11 1 2026-01-02T00:00:00Z
cache_unchanged
ok 'expired signed manifest leaves cache unchanged'
fixture 11 2
cache_unchanged
ok 'wrong signed schema leaves cache unchanged'
fixture
touch "$STATE/network-fail"
cache_unchanged
rm "$STATE/network-fail"
ok 'network failure leaves cache unchanged'
jq '.entries[0].build="11"' "$FIXTURES/release.json" > "$SANDBOX/edit.json"
mv "$SANDBOX/edit.json" "$FIXTURES/release.json"; sign_fixture
cache_unchanged
ok 'signed invalid BUILD type rejected'
fixture
jq '.expires="2099-02-30T00:00:00Z"' "$FIXTURES/release.json" > "$SANDBOX/edit.json"
mv "$SANDBOX/edit.json" "$FIXTURES/release.json"; sign_fixture
cache_unchanged
ok 'invalid UTC date rejected'
fixture
python3 - "$FIXTURES/release.json" <<'PY'
import sys
with open(sys.argv[1],"a") as f: f.write(" "*262144)
PY
cache_unchanged
ok 'oversize manifest rejected even if curl ignores the cap'
fixture
python3 - "$FIXTURES/release.json.sig" <<'PY'
import sys
with open(sys.argv[1],"a") as f: f.write(" "*1024)
PY
cache_unchanged
ok 'oversize signature rejected'
fixture
jq '.keyId="ffffffffffffffff"' "$FIXTURES/release.json.sig" > "$SANDBOX/edit.json"
mv "$SANDBOX/edit.json" "$FIXTURES/release.json.sig"
cache_unchanged
ok 'unknown signing key rejected'
fixture 10
assert_json "$("$HELPER" check)" '.available==false and .build==10'
touch "$STATE/network-fail"
cp "$XDG_CACHE_HOME/anchae-plugin/update.json" "$SANDBOX/good-cache"
cache_unchanged
assert_json "$("$HELPER" status)" '.update.available==false'
rm "$STATE/network-fail"
ok 'same BUILD plus failed check never invents an update'
fixture 9
assert_json "$("$HELPER" check)" '.available==false'
ok 'older BUILD is not an update'
fixture 12
assert_json "$("$HELPER" check)" '.available==true and .build==12'
echo '1.0.1+12' > "$ANCHAE_PLUGIN_ROOT/app-build-version.txt"
assert_json "$("$HELPER" status)" '.update.available==false'
ok 'newer BUILD available; status clears it immediately after install'
echo '1.0.0+10' > "$ANCHAE_PLUGIN_ROOT/app-build-version.txt"
fixture
jq '.entries += [(.entries[0] | .build=99 | .variant="other"),(.entries[0] | .build=98 | .withdrawn=true),(.entries[0] | .build=97 | .rolloutPercent=50),(.entries[0] | .build=96 | .channel="beta"),(.entries[0] | .build=95 | .os="mac"),(.entries[0] | .build=94 | .arch="arm64")]' "$FIXTURES/release.json" > "$SANDBOX/edit.json"
mv "$SANDBOX/edit.json" "$FIXTURES/release.json"; sign_fixture
assert_json "$("$HELPER" check)" '.build==11'
ok 'only stable linux x64 app fully rolled out non-withdrawn entry selected'
fixture
: > "$STATE/urls"
expect_fail env ANCHAE_PLUGIN_TEST=0 "$HELPER" check
assert_absent 'fixture\.invalid' "$STATE/urls"
rg -q '^https://get.dcode-labs.com/anchae/stable/release.json$' "$STATE/urls"
ok 'origin and public-key overrides ignored without TEST=1'

official="$XDG_CACHE_HOME/anchae-plugin/package/anchae-bin-1.0.1.11-1-x86_64.pkg.tar.zst"
reset; installed
settings '{"packageSource":"official"}'
assert_json "$("$HELPER" install)" '.ok and .launched'
assert_absent '"sudo"|"makepkg"|"curl"' "$STATE/calls"
archive_sha=$(sha256sum "$FIXTURES/anchae-1.0.1-11-linux-x64.tar.xz" | cut -d' ' -f1)
ok 'package install launches only the floating terminal'
worker_output=$(terminal_worker </dev/null)
[[ -z $worker_output ]]
[[ ! -e $STATE/reads ]]
assert_call sudo pacman -U --noconfirm --needed -- "$official"
assert_json "$("$HELPER" status)" '.operation.state=="done" and .operation.ok and .operation.finishedAt>=.operation.startedAt'
assert_absent '"omarchy-launch-floating-terminal-with-presentation"' "$STATE/calls"
ok 'official install builds and installs the package; success closes without reading a key or presentation'
rg -qx '_version=1.0.1' "$STATE/PKGBUILD"; rg -qx '_build=11' "$STATE/PKGBUILD"
rg -qxF "sha256sums=('$archive_sha')" "$STATE/PKGBUILD"
# Only the release values and the local source differ from the bundled recipe.
rg -qxF 'source=("${_archive}")' "$STATE/PKGBUILD"
[[ $(diff "$HERE/package/PKGBUILD" "$STATE/PKGBUILD" | rg -c '^>') -le 4 ]]
[[ ! -e $XDG_CACHE_HOME/anchae-plugin/package ]]
python3 - "$STATE/calls" <<'PY'
import json,sys
calls=[json.loads(x) for x in open(sys.argv[1])]
order=[calls.index(['sudo','-v']),next(i for i,c in enumerate(calls) if c[0]=='makepkg'),next(i for i,c in enumerate(calls) if c[:3]==['sudo','pacman','-U'])]
assert order==sorted(order),calls
PY
ok 'recipe gets the signed version, BUILD and hash; password comes first; build files are removed'
for current in 11 12; do
  echo "1.0.1+$current" > "$ANCHAE_PLUGIN_ROOT/app-build-version.txt"; : > "$STATE/calls"
  assert_json "$("$HELPER" _package update official '')" '.ok and (.message|contains("up to date"))'
  assert_absent '"sudo"|"makepkg"' "$STATE/calls"
done
ok 'an installed BUILD that is as new or newer is neither rebuilt nor downgraded'
echo '1.0.0+10' > "$ANCHAE_PLUGIN_ROOT/app-build-version.txt"
for problem in network-fail build-fail; do
  touch "$STATE/$problem"; : > "$STATE/calls"
  expect_fail "$HELPER" _package update official ''
  assert_absent '"-U"' "$STATE/calls"
  [[ ! -e $XDG_CACHE_HOME/anchae-plugin/package ]]
  rm "$STATE/$problem"
done
cp "$FIXTURES/release.json" "$SANDBOX/good-release"
sed -i 's/Fixture/Changed/' "$FIXTURES/release.json"; : > "$STATE/calls"
expect_fail "$HELPER" _package update official ''
assert_absent '"sudo"|"makepkg"' "$STATE/calls"
jq '.entries[0].path="anchae/stable/elsewhere.tar.xz"' "$SANDBOX/good-release" > "$FIXTURES/release.json"; sign_fixture
expect_fail "$HELPER" _package update official ''
assert_absent '"sudo"|"makepkg"' "$STATE/calls"
fixture
release_archive=$FIXTURES/anchae-1.0.1-11-linux-x64.tar.xz
cp "$release_archive" "$SANDBOX/good-archive"; cp "$FIXTURES/release.json" "$SANDBOX/good-release"
blocked() {
  : > "$STATE/calls"
  expect_fail "$HELPER" _package update official ''
  assert_absent '"makepkg"|"-U"' "$STATE/calls"
  [[ ! -e $XDG_CACHE_HOME/anchae-plugin/package ]]
}
head -c 5000000 /dev/zero > "$release_archive"; blocked
ok 'an oversized download is stopped and nothing is built or installed'
head -c "$(wc -c < "$SANDBOX/good-archive")" /dev/zero > "$release_archive"; blocked
head -c 10 "$SANDBOX/good-archive" > "$release_archive"; blocked
cp "$SANDBOX/good-archive" "$release_archive"
ok 'a changed or truncated download is rejected before makepkg'
for size in 0 536870913; do
  jq --argjson size "$size" '.entries[0].size=$size' "$SANDBOX/good-release" > "$FIXTURES/release.json"; sign_fixture; blocked
  assert_absent '"sudo"' "$STATE/calls"
done
cp "$SANDBOX/good-release" "$FIXTURES/release.json"; sign_fixture
ok 'a signed size of zero or above the plugin limit is refused before the password'
export ANCHAE_PLUGIN_MAX_UNPACKED=199999; blocked
export ANCHAE_PLUGIN_MAX_UNPACKED=200000
assert_json "$("$HELPER" _package update official '')" '.ok'
unset ANCHAE_PLUGIN_MAX_UNPACKED
ok 'a release that unpacks beyond the limit is rejected; one exactly at the limit is not'
assert_json "$(XZ_DEFAULTS=--memlimit-decompress=1MiB "$HELPER" _package update official '')" '.ok'
head -c 300 /dev/urandom > "$release_archive"
jq --arg sha "$(sha256sum "$release_archive" | cut -d' ' -f1)" '.entries[0] |= (.size=300 | .sha256=$sha)' "$SANDBOX/good-release" > "$FIXTURES/release.json"; sign_fixture; blocked
cp "$SANDBOX/good-archive" "$release_archive"; cp "$SANDBOX/good-release" "$FIXTURES/release.json"; sign_fixture
ok 'an archive that cannot be unpacked never counts as small; personal xz settings are ignored'
rm -rf -- "$XDG_CACHE_HOME"; mkdir -p "$SANDBOX/real cache"; ln -s "$SANDBOX/real cache" "$XDG_CACHE_HOME"
assert_json "$(XDG_CACHE_HOME="$XDG_CACHE_HOME/" PKGEXT=.pkg.tar "$HELPER" _package update official '')" '.ok'
assert_call sudo pacman -U --noconfirm --needed -- "$SANDBOX/real cache/anchae-plugin/package/${official##*/}"
rm -- "$XDG_CACHE_HOME"
ok 'a symlinked cache folder and personal makepkg settings do not break the build'
mkdir -p "$SANDBOX/keep"; touch "$SANDBOX/keep/file"
assert_json "$(build_dir="$SANDBOX/keep" "$HELPER" _package uninstall official '')" '.ok'
[[ -f $SANDBOX/keep/file ]]
ok 'a build_dir variable from the environment is never removed'
settings '{"packageSource":"aur"}'
expect_fail "$HELPER" install
assert_json "$("$HELPER" uninstall)" '.ok and .launched'
rm -rf -- "$XDG_RUNTIME_DIR/anchae-plugin"
ok 'an unknown source blocks installing but not removing'
ok 'network, build, signature and address problems install nothing and leave no build files'
expect_fail "$HELPER" _package update aur ''
ok 'the AUR, where the package name is not ours, is not a source'

dir="$SANDBOX/local packages; touch PWNED"
mkdir -p "$dir"
echo wanted > "$dir/anchae-bin-1-old.pkg.tar.zst"
touch -d '2001-01-01 UTC' "$dir/anchae-bin-1-old.pkg.tar.zst"
echo planted > "$dir/anchae-bin-2-new.pkg.tar.zst"
wanted=$(sha256sum "$dir/anchae-bin-1-old.pkg.tar.zst" | cut -d' ' -f1)
local_settings() { settings "$(jq -cn --arg dir "$1" --arg sha "$2" '{packageSource:"local",localPackageDir:$dir,localPackageSha256:$sha}')"; }
for bad in '' abc "$(printf '0%.0s' {1..64})"; do
  local_settings "$dir" "$bad"; : > "$STATE/calls"
  expect_fail "$HELPER" install
  assert_absent '"sudo"|terminal' "$STATE/calls"
done
ok 'a local package needs a SHA-256 that matches a file in the folder'
local_settings "$dir" "${wanted^^}"
assert_json "$("$HELPER" install)" '.ok and .launched'
terminal_worker </dev/null >/dev/null
private=$XDG_CACHE_HOME/anchae-plugin/package
assert_call sudo pacman -U --noconfirm --needed -- "$private/anchae-bin-1-old.pkg.tar.zst"
assert_absent 'anchae-bin-2-new' "$STATE/calls"
[[ ! -e $private ]]
[[ ! -e $STATE/reads ]]
[[ ! -e $HERE/PWNED && ! -e $SANDBOX/PWNED ]]
ok 'the local file is chosen by content, not by time, and installed from a private copy'
assert_json "$("$HELPER" _package install local "$dir/anchae-bin-1-old.pkg.tar.zst" '' "$wanted")" '.ok'
: > "$STATE/calls"
expect_fail "$HELPER" _package install local "$dir/anchae-bin-1-old.pkg.tar.zst"
expect_fail "$HELPER" _package install local "$dir/anchae-bin-2-new.pkg.tar.zst" '' "$wanted"
ANCHAE_PLUGIN_MAX_ARCHIVE=3 expect_fail "$HELPER" _package install local "$dir/anchae-bin-1-old.pkg.tar.zst" '' "$wanted"
ANCHAE_PLUGIN_MAX_ARCHIVE=3 expect_fail "$HELPER" install
assert_absent '"-U"' "$STATE/calls"
[[ ! -e $private ]]
ok 'the local worker checks the digest and size again before installing'
reset; installed
local_settings "$dir" "$wanted"
assert_json "$("$HELPER" install)" '.ok and .launched'
planted=$(sha256sum "$dir/anchae-bin-2-new.pkg.tar.zst" | cut -d' ' -f1)
cp "$dir/anchae-bin-1-old.pkg.tar.zst" "$SANDBOX/kept"; cp "$dir/anchae-bin-2-new.pkg.tar.zst" "$dir/anchae-bin-1-old.pkg.tar.zst"
local_settings "$dir" "$planted"
terminal_worker </dev/null >/dev/null 2>&1 || true
assert_absent '"-U"' "$STATE/calls"
cp "$SANDBOX/kept" "$dir/anchae-bin-1-old.pkg.tar.zst"
ok 'changing the file and the digest after launch does not change what gets installed'
mkdir -p "$private/mine"; cp "$SANDBOX/kept" "$private/mine/anchae-bin-1-old.pkg.tar.zst"
expect_fail "$HELPER" _package install local "$private/mine/anchae-bin-1-old.pkg.tar.zst" '' "$wanted"
[[ -f $private/mine/anchae-bin-1-old.pkg.tar.zst ]]
rm -r -- "$private"
ok 'a package inside the plugin cache is refused and kept'
expect_fail "$HELPER" _package install local "$dir/missing.pkg.tar.zst" '' "$wanted"
touch "$dir/wrong.pkg.tar.zst"
expect_fail "$HELPER" _package install local "$dir/wrong.pkg.tar.zst" '' "$wanted"
ln -s "$dir/anchae-bin-2-new.pkg.tar.zst" "$dir/anchae-bin-symlink.pkg.tar.zst"
expect_fail "$HELPER" _package install local "$dir/anchae-bin-symlink.pkg.tar.zst" '' "$wanted"
ok 'missing, wrong-name and symlink local package paths rejected'
mkdir -p "$SANDBOX/empty"
local_settings "$SANDBOX/empty" "$wanted"
expect_fail "$HELPER" install
local_settings relative "$wanted"
expect_fail "$HELPER" install
settings '{"packageSource":"other"}'
expect_fail "$HELPER" install
ok 'empty/relative local folder and invalid source rejected before terminal'
settings '{}'
touch "$STATE/package-fail"
expect_fail "$HELPER" _package update official ''
assert_json "$("$HELPER" status)" '.operation.state=="done" and .operation.ok==false'
rm "$STATE/package-fail"
ok 'worker failure publishes failed completion'
assert_json "$("$HELPER" _package uninstall official '')" '.ok'
assert_call sudo pacman -R --noconfirm anchae-bin
assert_json "$("$HELPER" status)" '.operation.ok and (.operation.message|contains("AnchaeProfiles"))'
ok 'uninstall runs pacman -R and reports kept profiles'

reset; installed
touch "$STATE/terminal-fail"
expect_fail "$HELPER" update
assert_json "$("$HELPER" status)" '.operation.state=="done" and .operation.ok==false'
rm "$STATE/terminal-fail"
ok 'terminal launch failure clears queued state'
assert_json "$("$HELPER" update)" '.ok and .launched'
expect_fail "$HELPER" install
ok 'duplicate launch refused while terminal is queued'
jq --argjson now "$(date +%s)" '.startedAt=($now-100)' "$XDG_RUNTIME_DIR/anchae-plugin/operation.json" > "$SANDBOX/edit.json"
mv "$SANDBOX/edit.json" "$XDG_RUNTIME_DIR/anchae-plugin/operation.json"
assert_json "$("$HELPER" status)" '.operation.state=="done" and .operation.ok==false'
ok 'cancelled terminal queue expires without hanging the UI'

reset; installed
for action in install update uninstall; do
  assert_json "$("$HELPER" "$action")" '.ok and .launched'
  terminal_worker </dev/null >/dev/null
done
[[ ! -e $STATE/reads ]]
assert_absent '"omarchy-launch-floating-terminal-with-presentation"' "$STATE/calls"
ok 'all public package commands return one JSON value and close on success'
assert_json "$("$HELPER" update)" '.ok and .launched'
touch "$STATE/package-fail"
if printf x | terminal_worker >"$STATE/worker-out" 2>"$STATE/worker-error"; then
  echo 'FAIL: terminal worker unexpectedly succeeded' >&2; exit 1
fi
[[ ! -s $STATE/worker-out && $(cat "$STATE/reads") == -rsn1 ]]
rg -q '아무 키나 누르면 닫힙니다 / Press any key to close' "$STATE/worker-error"
assert_json "$("$HELPER" status)" '.operation.state=="done" and .operation.ok==false'
ok 'failure alone prints bilingual close prompt, reads one key and preserves failure'

for launcher in floating plain; do
  reset; touch "$STATE/terminal-blocking"
  settings '{"packageSource":"official"}'
  [[ $launcher == floating ]] || mv "$SANDBOX/fakebin/omarchy-launch-floating-terminal" "$SANDBOX/plain-launcher"
  started=$SECONDS
  assert_json "$("$HELPER" install)" '.ok and .launched'
  (( SECONDS - started < 8 ))
  assert_call sudo pacman -U --noconfirm --needed -- "$official"
  assert_json "$("$HELPER" status)" '.operation.state=="done" and .operation.ok'
  [[ $launcher == floating ]] || mv "$SANDBOX/plain-launcher" "$SANDBOX/fakebin/omarchy-launch-floating-terminal"
  ok "blocking $launcher launcher releases the lock so the worker runs (no deadlock)"
done
reset; touch "$STATE/terminal-blocking" "$STATE/package-fail"
settings '{"packageSource":"official"}'
assert_json "$("$HELPER" install)" '.ok and .launched'
assert_json "$("$HELPER" status)" '.operation.state=="done" and .operation.ok==false'
ok 'worker failure inside a blocking terminal is not reported as a window that failed to open'
wait_done() {
  local i
  for ((i = 0; i < 100; i++)); do
    jq -e '.state=="done"' "$XDG_RUNTIME_DIR/anchae-plugin/operation.json" >/dev/null 2>&1 && return 0
    sleep 0.1
  done
  echo 'FAIL: operation did not finish' >&2; return 1
}
reset; touch "$STATE/terminal-blocking" "$STATE/terminal-slow" "$STATE/setsid-real"
settings '{"packageSource":"official"}'
started=$(date +%s%N)
assert_json "$("$HELPER" install)" '.ok and .launched'
elapsed_ms=$(( ($(date +%s%N) - started) / 1000000 ))
(( elapsed_ms < 3500 )) || { echo "FAIL: launch waited ${elapsed_ms}ms for a slow terminal" >&2; exit 1; }
# The helper already returned; the terminal must still be alive on its own.
kill -0 "$(cat "$STATE/terminal-pid")"
assert_json "$(cat "$XDG_RUNTIME_DIR/anchae-plugin/operation.json")" '.state=="queued"'
wait_done
assert_call sudo pacman -U --noconfirm --needed -- "$official"
assert_json "$("$HELPER" status)" '.operation.state=="done" and .operation.ok'
ok 'a terminal slower than the 2 s probe is reported launched and its worker still runs'
reset; touch "$STATE/terminal-blocking" "$STATE/setsid-real"
settings '{"packageSource":"official"}'
assert_json "$("$HELPER" install)" '.ok and .launched'
wait_done
my_sid=$(ps -o sid= -p $$ | tr -d ' ')
term_sid=$(cat "$STATE/terminal-sid")
[[ -n $term_sid && $term_sid != "$my_sid" ]] || { echo "FAIL: terminal shares session $my_sid" >&2; exit 1; }
[[ $term_sid == "$(cat "$STATE/terminal-pid")" ]]
ok 'the password terminal runs in its own session, detached from the caller'

reset
settings '{"packageSource":"official"}'
assert_json "$("$HELPER" install)" '.ok and .launched'
first=$(cat "$STATE/terminal-command")
# The first request expires (queued > 90s) and a second launch supersedes it.
jq -c '.startedAt -= 200' "$XDG_RUNTIME_DIR/anchae-plugin/operation.json" > "$STATE/op" && mv "$STATE/op" "$XDG_RUNTIME_DIR/anchae-plugin/operation.json"
assert_json "$("$HELPER" install)" '.ok and .launched'
second_token=$(jq -r .token "$XDG_RUNTIME_DIR/anchae-plugin/operation.json")
: > "$STATE/calls"
printf '%s' "$first" > "$STATE/terminal-command"
terminal_worker </dev/null >/dev/null 2>&1 || true
assert_absent '"makepkg"' "$STATE/calls"
assert_json "$(cat "$XDG_RUNTIME_DIR/anchae-plugin/operation.json")" '.state=="queued"'
[[ $(jq -r .token "$XDG_RUNTIME_DIR/anchae-plugin/operation.json") == "$second_token" ]]
ok 'an expired request does not run and leaves the newer queued request intact'
reset; touch "$STATE/terminal-fail"
settings '{"packageSource":"official"}'
expect_fail "$HELPER" install
jq -e '.state=="done" and .ok==false and (.token|length)>0' "$XDG_RUNTIME_DIR/anchae-plugin/operation.json" >/dev/null
ok 'a launcher that never opened marks only its own queued request as failed'

reset; installed
mv "$SANDBOX/fakebin/omarchy-launch-floating-terminal" "$SANDBOX/plain-launcher"
assert_json "$("$HELPER" update)" '.ok and .launched'
terminal_worker </dev/null >/dev/null
[[ ! -e $STATE/reads ]]
assert_call setsid uwsm-app -- xdg-terminal-exec --app-id=org.omarchy.terminal --title=Omarchy -e bash -c "$(cat "$STATE/terminal-command")"
assert_absent '"omarchy-launch-floating-terminal-with-presentation"' "$STATE/calls"
ok 'host without plain launcher uses inspected terminal argv without presentation'
mv "$SANDBOX/plain-launcher" "$SANDBOX/fakebin/omarchy-launch-floating-terminal"

for success in true false; do
  jq --argjson success "$success" --argjson now "$(date +%s)" \
    '.state="done" | .ok=$success | .startedAt=0 | .finishedAt=$now' \
    "$XDG_RUNTIME_DIR/anchae-plugin/operation.json" > "$SANDBOX/edit.json"
  mv "$SANDBOX/edit.json" "$XDG_RUNTIME_DIR/anchae-plugin/operation.json"
  assert_json "$("$HELPER" status)" ".operation.state==\"done\" and .operation.ok==$success"
  jq '.finishedAt-=601' "$XDG_RUNTIME_DIR/anchae-plugin/operation.json" > "$SANDBOX/edit.json"
  mv "$SANDBOX/edit.json" "$XDG_RUNTIME_DIR/anchae-plugin/operation.json"
  assert_json "$("$HELPER" status)" '.operation==null'
done
ok 'successful and failed results expire ten minutes after completion, not start'
jq 'del(.finishedAt) | .startedAt=0' "$XDG_RUNTIME_DIR/anchae-plugin/operation.json" > "$SANDBOX/edit.json"
mv "$SANDBOX/edit.json" "$XDG_RUNTIME_DIR/anchae-plugin/operation.json"
assert_json "$("$HELPER" status)" '.operation==null'
assert_json "$("$HELPER" update)" '.ok and .launched'
assert_json "$("$HELPER" status)" '.operation.state=="queued"'
ok 'legacy completed results expire; a new operation can start afterwards'

reset; installed
assert_json "$("$HELPER" set-default)" '.ok and .defaultBrowser'
assert_call xdg-mime default anchae.desktop x-scheme-handler/http
assert_call xdg-mime default anchae.desktop x-scheme-handler/https
ok 'set-default verifies browser and both URL associations'
reset; installed
touch "$STATE/default-fail"
expect_fail "$HELPER" set-default
ok 'set-default verification failure is reported'
reset; installed
touch "$STATE/mime-fail"
expect_fail "$HELPER" set-default
ok 'URL association verification failure is reported'
reset; installed
touch "$STATE/query-fail-https"
expect_fail "$HELPER" set-default
ok 'set-default rejects a failed HTTPS query even if its output matches'
reset
expect_fail "$HELPER" set-default
assert_absent '"xdg-settings"|"xdg-mime"' "$STATE/calls"
ok 'missing desktop entry prevents default-browser changes'
reset; installed
assert_json "$("$HELPER" open 'https://example.invalid/a;b?q=two words')" '.ok'
assert_call gtk-launch anchae 'https://example.invalid/a;b?q=two words'
assert_call setsid -f -w gtk-launch anchae 'https://example.invalid/a;b?q=two words'
ok 'open is detached and preserves URL argv without a terminal'
touch "$STATE/gtk-fail"
expect_fail "$HELPER" open
ln -s "$SANDBOX/fakebin/fake" "$ANCHAE_PLUGIN_ROOT/anchae"
assert_json "$("$HELPER" open 'https://example.invalid/a;b?q=two words')" '.ok'
assert_call setsid -f "$ANCHAE_PLUGIN_ROOT/anchae" 'https://example.invalid/a;b?q=two words'
ok 'failed gtk-launch falls back to detached binary and preserves URL argv'
touch "$STATE/app-fail"
expect_fail "$HELPER" open
rm "$STATE/app-fail"
ok 'failed desktop and binary launch return one JSON error'
mkdir "$SANDBOX/no-gtk"
for tool in realpath jq python3 pacman setsid; do
  ln -s "$(command -v "$tool")" "$SANDBOX/no-gtk/$tool"
done
assert_json "$(PATH="$SANDBOX/no-gtk" "$HELPER" open)" '.ok'
assert_call setsid -f "$ANCHAE_PLUGIN_ROOT/anchae"
ok 'missing gtk-launch falls back to detached binary'
touch "$STATE/setsid-fail"
expect_fail "$HELPER" open
rm "$STATE/setsid-fail" "$ANCHAE_PLUGIN_ROOT/anchae"
expect_fail env PATH="$SANDBOX/no-gtk" "$HELPER" open
expect_fail "$HELPER" open one two
reset
expect_fail "$HELPER" open
ok 'open returns exactly one JSON error for both launch failures or invalid input'

reset; installed
assert_json "$("$HELPER" notify)" '.ok'
touch "$STATE/setsid-fail"
expect_fail "$HELPER" notify
ok 'public notify success and launch failure each return one JSON value'

reset; installed; fixture
"$HELPER" check >/dev/null
"$HELPER" _notify
assert_call omarchy-shell shell summon io.github.ai-dico.anchae '{}'
"$HELPER" _notify
[[ $(rg -c '"notify-send"' "$STATE/calls") == 1 ]]
assert_json "$(cat "$XDG_CACHE_HOME/anchae-plugin/notified.json")" '.==[11]'
ok 'notification click opens panel; the same BUILD is never notified twice'
fixture 12
"$HELPER" check >/dev/null
"$HELPER" _notify
[[ $(rg -c '"notify-send"' "$STATE/calls") == 2 ]]
ok 'a new BUILD gets one new notification'
fixture 13
"$HELPER" check >/dev/null
touch "$STATE/notify-fail"
"$HELPER" _notify
assert_json "$(cat "$XDG_CACHE_HOME/anchae-plugin/notified.json")" '.==[11,12]'
ok 'failed notification delivery does not mark BUILD notified'
settings '{"checkUpdates":false}'
: > "$STATE/calls"
"$HELPER" _notify
assert_absent '"notify-send"' "$STATE/calls"
ok 'disabled update checks suppress background notices'
settings '{"language":"ko"}'
assert_json "$("$HELPER" status)" '.language=="ko"'
expect_fail "$HELPER" invalid
rg -q '알 수 없는 명령' "$STATE/error"
settings '{"language":"auto"}'
assert_json "$(LC_ALL=ko_KR.UTF-8 "$HELPER" status 2>/dev/null)" '.language=="ko"'
assert_json "$(LC_ALL=C "$HELPER" status)" '.language=="en"'
ok 'explicit and automatic Korean/English language selection'

node - "$HERE/Service.qml" <<'JS'
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const qml = fs.readFileSync(process.argv[2], 'utf8');
const check = qml.match(/function checkNow\(\) (\{[\s\S]*?\n    \})/)[1];
const exited = qml.match(/id: statusProc[\s\S]*?onExited: (function\(code\) \{[\s\S]*?\n        \})/)[1];
const timer = qml.match(/interval: 21600000\s+running: ([^\n]+)/)[1];
const checkProc = { running: false };
const root = {
  status: { installKind: 'none', settings: {} }, loaded: false,
  initialCheck: false, checkError: 'old error',
  get checksEnabled() { return this.status.settings.checkUpdates !== false },
  text(ko, en) { return en }
};
const statusOut = { text: '' };
// QML's unqualified status/checkError properties resolve against root.
const context = vm.createContext({ root, checkProc, statusOut });
root.checkNow = () => vm.runInContext('with(root) { (function() ' + check + ').call(root) }', context);
const onExited = vm.runInContext('(' + exited + ')', context);
function reload(kind, enabled = true) {
  statusOut.text = JSON.stringify({ installKind: kind, settings: { checkUpdates: enabled }, problems: [], desktopFile: false, update: {available:false} });
  onExited(0);
}
for (const kind of ['none', 'direct', 'unknown']) {
  reload(kind);
  root.checkNow();
  assert.equal(checkProc.running, false, kind + ' must not check');
  assert.equal(vm.runInContext(timer, context), false, kind + ' timer must be stopped');
}
reload('pacman');
assert.equal(checkProc.running, true, 'installing pacman starts the initial check');
assert.equal(root.checkError, '', 'starting a check clears its previous error');
assert.equal(vm.runInContext(timer, context), true);
checkProc.running = false;
reload('pacman');
assert.equal(checkProc.running, false, 'status polling must not recheck');
reload('pacman', false);
assert.equal(vm.runInContext(timer, context), false);
reload('pacman', true);
assert.equal(checkProc.running, true, 'reenabling starts a check');
checkProc.running = false;
reload('none');
reload('pacman', false);
assert.equal(checkProc.running, false, 'disabled checks stay off after install');
reload('direct');
reload('pacman');
assert.equal(checkProc.running, true, 'reinstalling starts a check');
checkProc.running = false;
const lastGood = root.status;
for (const [code, text] of [[124, statusOut.text], [1, ''], [0, ''], [0, 'null'], [0, '{}'],
    [0, '{"installKind":"pacman","settings":{}}'], [0, '{"installKind":"invalid"}']]) {
  statusOut.text = text;
  onExited(code);
  assert.equal(root.loaded, false);
  assert.equal(root.statusFailed, true);
  assert.equal(root.status, lastGood);
  root.checkNow();
  assert.equal(checkProc.running, false);
  assert.equal(vm.runInContext(timer, context), false);
}
reload('pacman');
assert.equal(root.loaded, true);
assert.equal(root.statusFailed, false);
assert.equal(checkProc.running, false, 'recovery should not repeat an update check');
JS
ok 'service checks and six-hour timer run only for pacman, including install transitions'

printf 'PASS: %d helper tests (fake PATH; no system changes or network)\n' "$count"
