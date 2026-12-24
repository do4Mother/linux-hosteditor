# Local proxy and redesign

**Why:** open a client site (for example `stg2.example.com`) from the local dev server with one switch, without editing any file in the site's repository.

**Behaviour**
- On: the domain points to 127.0.0.1 and `http://` and `https://` reach the dev server port.
- Off: the hosts entry is gone and the domain opens the real site.
- Closing the app removes every rule, also after a crash. The switches are remembered and applied again at the next start.

**How**
- The app runs the proxy on two random loopback ports. It sends the real domain in `Host` and `X-Forwarded-Host`. If the dev server refuses that domain, `Host` becomes `localhost:<port>`. It never sends `X-Forwarded-For`.
- Vite's live reload port is rewritten in `/@vite/client`, so its WebSocket also goes through the proxy.
- The root helper listens on 127.0.0.1:80 and :443 and only copies bytes to the app's ports. It reads no HTTP. When its stdin closes it empties the managed block and exits.
- The proxy answers only for domains that are on, so other websites cannot reach the dev server through it.
- The AppImage installs the helper as root in `/usr/local/libexec`, sent over stdin and checked by SHA-256. The app runs a helper as root only if root alone can change it.
- Certificates are made with `openssl` in `~/.config/hosteditor/certs` (owner only). The authority is limited to the listed domains and its key is deleted after signing. `certutil` adds the authority to Chrome and Firefox when the user presses the button.

**Approaches considered:** a systemd service (survives closing the app, so rejected), patching the site's repository (can leak into commits), and this one.
