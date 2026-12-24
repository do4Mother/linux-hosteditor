# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

`hosteditor` is a Flutter app for Linux that sends client domains to a local dev server while it is open. See `README.md` for behaviour and `docs/local-proxy-design.md` for the reasons.

## Commands

```bash
flutter pub get          # install deps
flutter run -d linux     # run desktop app
flutter analyze          # lint (must be clean — zero issues is the bar)
flutter test             # run widget tests
flutter test test/widget_test.dart --name "renders"  # single test by name
```

## Architecture

- `main.dart` wires the services together. State lives in `lib/providers/providers.dart`; widgets read it with `ConsumerWidget`.
- `RedirectEngine.apply(hosts)` makes the computer match the list: proxy, helper ports, hosts file. `HostsNotifier.sync` runs it one at a time and always ends with the latest list.
- `helper/` runs as root. Keep it small: it writes the hosts block and copies bytes, and must empty the block when its stdin closes. HTTP belongs in `LocalProxy`, without root.
- `LocalProxy` sends the real domain in `Host`, and `localhost` only to dev servers that refuse it.
- `LocalProxy` must refuse domains that are off, and must not send `X-Forwarded-For`.
- Change the major version in `helper/bin/hosteditor_helper.dart` when the app needs a newer helper, and update the check in `HelperClient`.

### UI

Teal (`AppColors.on`) means "on" and marks the main button; use it for nothing else. Never show state by colour alone. No em dashes in UI text.

### Tests

`test/fakes.dart` has the store, engine and certificate fakes. `test/flutter_test_config.dart` loads the real fonts, so overflow errors are real.
