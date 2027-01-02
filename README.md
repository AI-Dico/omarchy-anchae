# Anchae for Omarchy

**A free browser your own AI agent can work in, installed from the Omarchy bar.**

![Anchae on Omarchy with a Wikipedia article open](browser.jpg)

[Anchae](https://get.dcode-labs.com/?lang=en) (안채) is an agent browser. Connect Claude Code or Codex over MCP, or
use a local model such as Ollama, and let it read and fill in pages in the tabs
where you are already signed in. On first launch you choose how much it may do. The
preselected level can sign in for you and asks before every payment.

This plugin adds a small house icon to the bar. Click it to install, open, update
or remove Anchae, or to make it your default browser. No terminal commands needed
after this one:

## Install

```bash
omarchy plugin add https://github.com/AI-Dico/omarchy-anchae --enable
```

1. Click the house icon in the bar.
2. Click **Install Anchae** and enter your password. The download is about 180 MB.
3. Click **Open**.

![Installing Anchae from the panel and opening it for the first time](preview.gif)

The download and build are sped up here. The real install took about four minutes.

Requires Omarchy 4.0.6 or newer on x86_64.

## Connect your agent

In Anchae, open **Settings › External agent connections** and register Claude Code or
Codex. This is the recommended way: Anchae recognizes your agent and gives it its tabs
back after a reconnection.

You can also connect from the agent's side with the
[Anchae plugin](https://github.com/AI-Dico/anchae-plugin), which also supports the
Antigravity CLI and needs Node.js 18 or newer. In Claude Code:

```
/plugin marketplace add AI-Dico/anchae-plugin
/plugin install anchae@anchae
```

Use one of the two, not both, or your agent can see two Anchae connections.

## Update

The browser and this plugin update separately.

| | How you know | How to update |
| --- | --- | --- |
| **Anchae browser** | A dot on the icon and one notification per new version | Click **Update** in the panel |
| **This plugin** | `omarchy plugin update` lists the changes | Run the two commands below |

```bash
omarchy plugin update io.github.ai-dico.anchae
omarchy restart shell
```

Restart the shell after updating the plugin. Until then Omarchy can keep showing the
previous panel.

## Remove

Click **Remove** in the panel to uninstall the browser. Your profiles are kept. Then
remove the plugin:

```bash
omarchy plugin remove io.github.ai-dico.anchae
```

## How installation works

The plugin installs Anchae from its official server. It reads the signed release
list, downloads the newest public bundle from `get.dcode-labs.com`, checks it
against the signed SHA-256, and builds a normal pacman package with the recipe in
[`package/`](package/PKGBUILD). The build needs about 2 GB of free space in your
cache folder, which is cleaned up afterwards. You can also select a local package
folder.

`anchae-bin` is not published on the AUR. A package with that name there does not
come from us.

## The panel

Package operations open Omarchy's floating password terminal, which closes
automatically on success. Only failures wait for a key to close. Opening the
browser, checking updates, and changing the default browser do not open a terminal.
Removal asks for confirmation inside the panel.

The panel takes the whole screen and the keyboard, so it steps aside while a
password terminal is open and returns when the operation succeeds. After a
failure it stays closed, because the terminal is still showing the error. It
also closes once the browser has opened.

The panel checks the default browser and the HTTP and HTTPS handlers. It
keeps the selection button available if either scheme points elsewhere or
the desktop cannot confirm the selection. Reading status never changes it.
On Omarchy versions that route web links through `omarchy-browser.desktop`, the
panel checks the browser those links are handed to.

## Settings

Use the Anchae widget settings in Omarchy's bar settings. Settings are stored
inline on its entry in `~/.config/omarchy/shell.json`:

| Setting | Values / default | Meaning |
| --- | --- | --- |
| `packageSource` | `official` (default), `local` | Official server or a locally built Arch package |
| `localPackageDir` | Empty string | Absolute folder path that holds the `anchae-bin-*.pkg.tar.zst` file |
| `localPackageSha256` | Empty string | Required with `local`. Only the package with this SHA-256 is installed; print it with `sha256sum FILE` |
| `checkUpdates` | `true` | For pacman installs, check on service load and every six hours; notify once per new BUILD |
| `language` | `auto` (default), `ko`, `en` | `auto` uses the message locale; Korean for `ko`, English otherwise |

For example, an entry in `bar.layout.right` can be:

```json
{
  "id": "io.github.ai-dico.anchae",
  "packageSource": "local",
  "localPackageDir": "/home/you/packages",
  "localPackageSha256": "<64 hex digits from sha256sum>",
  "checkUpdates": true,
  "language": "auto"
}
```

When enabled only as a service/panel, the same inline fields can be set on its
object in `plugins[]`. A bar entry takes precedence. Settings changes are read
within 30 seconds (two seconds while the panel is open). Disabling background
checks also suppresses notifications; the panel's manual check remains available.

## Installation ownership and data

A managed installation requires both `pacman -Q anchae-bin` and the marker
`/opt/anchae/.install-kind` containing `pacman`. The browser version comes from
`/opt/anchae/app-build-version.txt`. Installs and
upgrades run `makepkg` as your user, which may add missing dependencies with
pacman, and then `sudo pacman -U --noconfirm --needed`. The download may not be
larger than the size in the signed release information (at most 512 MB), and it
is rejected when it would unpack to more than 2 GB. Local packages use the same
`pacman -U` step, from a private copy whose SHA-256 matches the settings. An installed BUILD is never downgraded by the official source.
Removal uses
`sudo pacman -R --noconfirm anchae-bin`. Package selection happens in the panel;
successful operations require only the sudo password, with no confirmation keys.

An official curl installation has `/opt/anchae/.install-files`. For those
installations the panel offers Open and Set as default browser and directs you
to the app updater. Conflicting ownership is treated conservatively: the plugin
refuses package changes until ownership is resolved.

Removal keeps browser data. The Linux browser source defines the default data
folders as `${XDG_CONFIG_HOME:-~/.config}/DcodeLabs/Anchae` and
`${XDG_CONFIG_HOME:-~/.config}/DcodeLabs/AnchaeProfiles`. An app-level
`ANCHAE_USER_DATA_DIR` override is also untouched. The plugin never deletes profiles.

The update cache and notification history are in
`${XDG_CACHE_HOME:-~/.cache}/anchae-plugin/`. Package progress is stored atomically
in `$XDG_RUNTIME_DIR/anchae-plugin/operation.json` (cache fallback when the runtime
directory is unavailable). The panel polls this state to refresh after a detached
terminal finishes, including failures and cancellations. Completed results expire
from status after ten minutes, measured from completion.

## Privacy and verification

Update checks fetch only the signed manifest and its detached signature from
`https://get.dcode-labs.com/anchae/stable/release.json` and `release.json.sig`.
No browsing history, profile contents, installed version, or other personal
information is sent. No browser payload is downloaded by the update checker.
Installing or updating downloads the browser from the same server and any missing
dependencies from your configured pacman repositories.

The helper pins the official current and spare ECDSA P-256 keys, verifies the
original manifest bytes using OpenSSL, checks schema and expiry, caps manifest
and signature sizes, and uses HTTPS with connection and total request timeouts.
It selects only public `stable/linux/x64/app` entries that are fully rolled out
and not withdrawn. Failed checks leave the previous cache untouched and show a
retry message in the panel. Status queries never use the network.
The panel shows the selected package source before installation. Each status
read has an eight-second deadline and two seconds of termination grace. If a
read fails, the panel hides stale controls, cancels a pending removal
confirmation and offers Retry now. The next poll also retries the read.
No package action is replayed. An expired cache or an unreadable installed
BUILD cannot result in an “Up to date” label. Notices compare
BUILD numbers with the current installation and hide expired cached updates.

The helper needs Bash, jq, OpenSSL, curl, coreutils, util-linux (`flock`, `setsid`),
pacman, xdg-utils, libnotify's `notify-send`, and Omarchy's floating terminal
launcher. If `omarchy-launch-floating-terminal` is unavailable, the plugin uses
the host presentation launcher's terminal argv without its presentation wrapper.
Opening prefers GTK's `gtk-launch` and falls back to `/opt/anchae/anchae` if it is
missing or fails. The official source needs `makepkg` and the `base-devel` group,
which Omarchy includes. QML uses the host's
Quickshell, QtQuick Controls, `qs.Commons`, and `qs.Ui` modules.

## Development checks

```bash
tests/helper.sh
tests/default-browser.sh
tests/service.sh
OMARCHY_PATH=/usr/share/omarchy tests/validate.sh
```

The default browser test uses real xdg-utils in a temporary home with the
generic desktop backend. It needs desktop-file-utils. Pass an optional
path to an extracted `anchae.desktop` to check the packaged URL handlers.
It never launches a browser or connects to the desktop session.

The service test runs Quickshell offscreen with a temporary home and a fake
helper. It checks malformed status replies, failure, timeout and automatic
recovery without starting a package action. Allow about twelve seconds.

The helper suite needs Python 3 and Node.js in addition to the helper dependencies. It creates
a temporary P-256 keypair with OpenSSL and fakes all package, desktop, network,
notification, and launch commands. It does not install anything or change the
machine's default browser. Validation compares `qmllint` messages with the
installed Auto Update/HWP plugins or, on a clean Omarchy 4.6 installation,
with the built-in menu, emoji and bar components. The fallback allows only
known dynamic theme and PanelWindow diagnostics. Shellcheck runs when installed.

Test-only `ANCHAE_PLUGIN_ORIGIN` and `ANCHAE_PLUGIN_PUBKEYS_FILE` overrides require
`ANCHAE_PLUGIN_TEST=1`. The public-key fixture is a JSON object mapping key IDs to
base64 SPKI DER public keys. The same gate permits `ANCHAE_PLUGIN_ROOT` and
`ANCHAE_PLUGIN_DESKTOP_DIR` to redirect installation fixtures. Production ignores
all four overrides. Internal `_package` and `_notify` commands are worker entry
points, not additional user actions.

## License

The plugin is available under the [MIT License](LICENSE). The Anchae browser it
installs is separate, proprietary software with its own terms and third-party
licenses, installed in `/usr/share/licenses/anchae-bin/`.

The page in the first screenshot is
[Gyeongbokgung](https://en.wikipedia.org/wiki/Gyeongbokgung) by Wikipedia
contributors, CC BY-SA 4.0. Its palace photo is by Seoul Tourism Archive (서울관광
아카이브), KOGL Type 1.

## 한국어 안내

안채는 내 AI 에이전트와 함께 쓰는 무료 브라우저입니다. 막대의 집 아이콘을 누르면
설치·열기·기본 브라우저 지정·업데이트·제거를 할 수 있습니다. 암호 창은 설치와
제거 같은 패키지 작업에만 나타납니다. 직접 설치한 안채는 앱의 업데이터를 이용해
주세요. 제거해도 프로필은 남습니다.

한국어 환경에서는 한국어로 표시됩니다. 설정의 `language`를 `ko` 또는 `en`으로
지정할 수도 있습니다. 업데이트 확인은 서명된 공개 정보만 받으며 개인 정보를
전송하지 않습니다.

**AI 연결:** 안채의 설정 › 외부 에이전트 연결에서 Claude Code나 Codex를 등록하는 것을 권합니다.
AI 쪽에서 설치하려면 [안채 플러그인](https://github.com/AI-Dico/anchae-plugin)을 쓰세요.
Antigravity CLI도 됩니다. 둘 중 하나만 쓰면 됩니다.
