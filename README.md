# hosteditor

Open a real domain, such as `www.example.com`, from the dev server on your computer. One switch turns it on, over `http://` and `https://`, and your project needs no changes.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/window-dark.png">
  <img src="docs/screenshots/window-light.png" width="1000" alt="The hosteditor window: a list of domains with a switch each. Two open a dev server on this computer, one goes to another server, and two open the real site.">
</picture>

## Install

Download [hosteditor-x86_64.AppImage](https://github.com/do4Mother/linux-hosteditor/releases/latest/download/hosteditor-x86_64.AppImage), or use the terminal:

```bash
curl -fLO https://github.com/do4Mother/linux-hosteditor/releases/latest/download/hosteditor-x86_64.AppImage
chmod +x hosteditor-x86_64.AppImage
./hosteditor-x86_64.AppImage
```

You need:

- A 64-bit Intel or AMD computer with glibc 2.35 or newer: Ubuntu 22.04, Debian 12, Fedora 36, current Arch, or later. Alpine does not work, and NixOS needs `appimage-run`.
- GTK 3, FUSE, `openssl` and `pkexec` (part of polkit). Most desktops have them.
- A polkit password prompt. GNOME, KDE, Cinnamon and XFCE have one. On Hyprland, Sway or i3, install one such as `polkit-gnome` and start it with your session.

## Use

1. Start your dev server.
2. Press **Add domain**, then enter the domain and the port of your dev server.
3. Enter your admin password. The first time it asks twice: to install its helper and to run it.
4. For `https://`, press **Trust certificate** and restart your browser. Do this again after you add a domain.
5. Press **Open**.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/add-dark.png">
  <img src="docs/screenshots/add-light.png" width="1000" alt="The Add domain dialog, with fields for the domain, where to send it, and the dev server port.">
</picture>

Turn a domain off to get the real site back. Closing the app turns everything off, also after a crash, and your switches come back at the next start. After a power cut the rules stay until you open the app again.

A domain can also go to another server: choose **Another server** and enter its IP address.

## Which domain your site sees

Your site gets the real domain in the `Host` header, as in production. Some dev servers refuse domains that their config does not list, for example Vite and webpack-dev-server. For those the app sends `Host: localhost:<port>`, so the site still opens, and says so next to the domain. If your site chooses content by its domain, either:

- allow the domain in the dev server config (`server.allowedHosts` in Vite, `devServer.allowedHosts` in webpack), or
- read `X-Forwarded-Host`, which always has the real domain.

Live reload is tested with Vite, webpack-dev-server and Next.js.

## Problems

| What you see | What to do |
|---|---|
| "Nothing is running on port ..." | Start your dev server, or correct the port with **Edit**. |
| "Another program is using port 80" (or 443) | Stop the program that uses it, often nginx, Apache or Docker. |
| The browser warns about the certificate | Press **Trust certificate**, then restart the browser. |
| The local site still shows after you turn it off | Restart the browser. It can remember the old address for a while. |
| `curl` or Node refuses `https://` | Give it `~/.config/hosteditor/certs/ca.pem`, for example `curl --cacert`. |
| A Docker container opens the real site | Containers have their own hosts file, which the app does not change. |

## What it changes on your computer

- **`/etc/hosts`:** a marked block with the domains that are on. Everything outside it is left alone.
- **A helper that runs as root** while the app is open. It writes that block and copies bytes from ports 80 and 443 to the app. It reads no HTTP. The AppImage installs it as `/usr/local/libexec/hosteditor-helper`, owned by root.
- **A certificate authority** in `~/.config/hosteditor/certs`, readable only by you. Browsers trust it only after you press **Trust certificate**, which covers Chrome, Firefox and browsers built on them, also from Flatpak or Snap once they have been opened. It is valid only for the domains in your list and their subdomains, for about a year, and its key is deleted after it signs. Never share that folder: with `site.key`, someone could imitate those domains to your browser.

The proxy answers only for domains that are on.

### Remove it

```bash
sudo rm /usr/local/libexec/hosteditor-helper
certutil -D -d sql:$HOME/.pki/nssdb -n "Hosteditor local authority"
```

In Firefox, delete "Hosteditor local authority" under Settings, Certificates, Authorities. Then delete the AppImage and the folder `~/.config/hosteditor`.

## Building from source

You need the Flutter SDK with Linux desktop support, and Dart 3.12 or newer. Building the AppImage also needs `certutil`.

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
| `/usr/share/polkit-1/actions/com.hosteditor.apply.policy` | Polkit action that pins privileged execution to the helper path |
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

## Releases

Every merge to the main branch is tested, built, started on clean Ubuntu, Debian and Fedora systems, and released by `.github/workflows/appimage.yml`. The version is the first two numbers in `pubspec.yaml` plus the build number.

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
docs/          Design notes and screenshots
```

The fonts are Atkinson Hyperlegible Next and Mono, under the licence in `assets/fonts/OFL.txt`.
