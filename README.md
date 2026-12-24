# hosteditor

A Linux desktop app that opens a client's domain from your local dev server with one switch, over `http://` and `https://`. The site's repository needs no changes.

## How it works

- **On:** the domain points to `127.0.0.1`, and a proxy inside the app passes it to your dev server's port. A domain can also go to another server's IP address, without the proxy.
- **Off:** the domain opens the real site.
- **Closing the app turns everything off**, also after a crash. Your switches come back at the next start. After a power cut the rules stay until you open the app again.
- Changes go into a marked block of `/etc/hosts`. Everything outside it is left alone.
- `hosteditor-helper` runs as root through `pkexec` while the app is open. It writes that block and copies bytes from ports 80 and 443 to the app. It reads no HTTP.
- The proxy answers only for domains that are on.

### Which domain your site sees

Your site gets the real domain in the `Host` header, as in production. Some dev servers refuse domains that their config does not list, for example Vite and webpack-dev-server. For those the app sends `Host: localhost:<port>`, so the site still opens, and says so next to the domain. If your site chooses content by its domain, either:

- allow the domain in the dev server config (`server.allowedHosts` in Vite, `devServer.allowedHosts` in webpack), or
- read `X-Forwarded-Host`, which always has the real domain.

Live reload is tested with Vite, webpack-dev-server and Next.js.

### HTTPS

The app makes a certificate authority with `openssl` in `~/.config/hosteditor/certs`, readable only by you. Press **Trust certificate** to add it to Chrome and Firefox with `certutil`, then restart the browser. The authority is valid only for the domains in your list and their subdomains, and its key is deleted after it signs. Adding a domain therefore makes a new one, which you trust again. It also expires after about a year. Anyone who gets `site.key` could imitate the domains in your list to your browser, so never share that folder. This includes browsers installed with Flatpak or Snap, once they have been opened. Other programs, such as `curl` and Node, need to be given `~/.config/hosteditor/certs/ca.pem`.

To stop trusting it: `certutil -D -d sql:$HOME/.pki/nssdb -n "Hosteditor local authority"`, the same for your Firefox profile folder, then delete the `certs` folder.

## Install

Download [hosteditor-x86_64.AppImage](https://github.com/do4Mother/linux-hosteditor/releases/latest/download/hosteditor-x86_64.AppImage), then:

```bash
chmod +x hosteditor-x86_64.AppImage
./hosteditor-x86_64.AppImage
```

It runs on 64-bit Intel and AMD desktops with glibc 2.35 or newer (Ubuntu 22.04, Debian 12, Fedora 36, current Arch) that have GTK 3, FUSE and the programs under [Requirements](#requirements). It does not run on Alpine, and NixOS needs `appimage-run`.

Root cannot read inside a running AppImage, so the first start installs the helper as `/usr/local/libexec/hosteditor-helper`, owned by root. That start asks for your password twice: to install the helper and to run it. So does the first start after an update that changes the helper. To remove it: `sudo rm /usr/local/libexec/hosteditor-helper`.

Every merge to the main branch is tested, built, started on clean Ubuntu, Debian and Fedora systems, and released by `.github/workflows/appimage.yml`. The version is the first two numbers in `pubspec.yaml` plus the build number.

## Building from source

```bash
flutter pub get
cd helper && dart pub get && cd ..
make -C linux/packaging build
```

`make -C linux/packaging appimage` also packs `build/hosteditor-x86_64.AppImage`.

`make build` runs both `flutter build linux --release` and `dart compile exe` on the helper.

## Installing system-wide

```bash
sudo make -C linux/packaging install
```

This installs:

| Path | Purpose |
|---|---|
| `/usr/bin/hosteditor` | Launcher for the GUI |
| `/usr/libexec/hosteditor-helper` | Privileged helper (NOT setuid) |
| `/usr/share/polkit-1/actions/com.hosteditor.apply.policy` | Polkit action — pins privileged execution to the helper path |
| `/usr/share/applications/hosteditor.desktop` | Desktop menu entry |
| `/usr/lib/hosteditor/` | Flutter bundle |

To uninstall: `sudo make -C linux/packaging uninstall`.

`PREFIX` and `DESTDIR` are both honored, so this works the same for distro packagers.

## Running in development

No install, root or password is needed: work on a scratch hosts file and unprivileged ports.

```bash
cp /etc/hosts /tmp/hosteditor-hosts
HOSTEDITOR_HELPER_DIRECT=1 \
HOSTEDITOR_HELPER_PATH="$PWD/helper/build/hosteditor-helper" \
HOSTEDITOR_TARGET_HOSTS=/tmp/hosteditor-hosts \
HOSTEDITOR_HTTP_PORT=18081 HOSTEDITOR_HTTPS_PORT=18443 \
HOSTEDITOR_DB_PATH=/tmp/hosteditor-dev.json \
HOSTEDITOR_CERT_DIR=/tmp/hosteditor-certs \
flutter run -d linux
```

`pkexec` clears the environment, so these variables never reach the installed helper.

## Tests

```bash
flutter test                           # Flutter side
flutter analyze                        # must be clean
(cd helper && dart test && dart analyze)   # helper side
```

Tests use temporary files and random ports. They never touch the real `/etc/hosts` or your browser.

## Requirements

- Linux desktop with a polkit authentication agent running in your session. Every mainstream desktop (GNOME, KDE, Cinnamon, XFCE) ships one. Tiling WMs (Hyprland, Sway, i3) usually need `polkit-gnome` or equivalent installed and autostarted.
- `pkexec` (part of polkit) and `openssl`.
- `certutil` (package `nss`, `libnss3-tools` or `nss-tools`), only without the AppImage, which contains it.
- Flutter SDK with Linux desktop support enabled.
- Dart SDK ≥ 3.12.0.

## Project layout

```
lib/
  models/      Host
  providers/   Riverpod state, see providers.dart
  services/    RedirectEngine, LocalProxy, Certificates, HelperClient, HostStore, HostsFileWriter
  theme/       Colours and theme, dark and light
  widgets/     Window, row, dialog
helper/        The root helper, a separate Dart project
linux/packaging/  Polkit policy, .desktop entry, install Makefile
docs/          Design notes
```

The fonts are Atkinson Hyperlegible Next and Mono, under the licence in `assets/fonts/OFL.txt`.
