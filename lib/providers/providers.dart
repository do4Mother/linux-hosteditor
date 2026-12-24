import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/host.dart';
import '../services/certificates.dart';
import '../services/host_store.dart';
import '../services/redirect_engine.dart';

final hostStoreProvider = Provider<HostStore>((ref) => throw UnimplementedError('must be overridden'));
final engineProvider = Provider<RedirectEngine>((ref) => throw UnimplementedError('must be overridden'));
final certificatesProvider = Provider<Certificates>((ref) => throw UnimplementedError('must be overridden'));

/// Whether the computer matches the switches.
sealed class SyncStatus {
  const SyncStatus();
}

class Synced extends SyncStatus {
  const Synced();
}

class Syncing extends SyncStatus {
  const Syncing();
}

class SyncFailed extends SyncStatus {
  final String reason;
  const SyncFailed(this.reason);
}

final syncStatusProvider = StateProvider<SyncStatus>((ref) => const Synced());

/// The last thing that happened, and the list to go back to on Undo.
typedef Notice = ({String text, List<Host>? undo});

final noticeProvider = StateProvider<Notice?>((ref) => null);

/// Null while the saved list is being read.
class HostsNotifier extends Notifier<List<Host>?> {
  Future<void>? _running;
  bool _changedWhileRunning = false;

  @override
  List<Host>? build() {
    Future.microtask(_load);
    return null;
  }

  Future<void> _load() async {
    try {
      state = _sorted(await ref.read(hostStoreProvider).load());
    } catch (e) {
      state = const [];
      ref.read(syncStatusProvider.notifier).state = SyncFailed('Your saved list could not be read: $e');
      return;
    }
    await sync();
  }

  List<Host> get _hosts => state ?? const [];

  void toggle(Host host) {
    final on = !host.active;
    _change(
      [for (final h in _hosts) h.id == host.id ? h.withActive(on) : h],
      !on
          ? '${host.hostname} opens the real site again.'
          : host.isLocal
          ? '${host.hostname} now opens your local site.'
          : '${host.hostname} now goes to ${host.target}.',
    );
  }

  void turnAllOff() => _change([for (final h in _hosts) h.withActive(false)], 'All domains open the real site.', canUndo: true);

  /// Adds [host], or replaces the one with the same id.
  void save(Host host) {
    final isNew = _hosts.every((h) => h.id != host.id);
    _change(
      [
        for (final h in _hosts)
          if (h.id != host.id) h,
        host,
      ],
      isNew ? 'Added ${host.hostname} and turned it on.' : 'Saved ${host.hostname}.',
    );
  }

  void remove(Host host) =>
      _change([for (final h in _hosts) if (h.id != host.id) h], 'Removed ${host.hostname}.', canUndo: true);

  void undo() {
    final before = ref.read(noticeProvider)?.undo;
    if (before != null) _change(before, 'Restored.');
  }

  int nextId() => _hosts.fold(0, (highest, h) => h.id > highest ? h.id : highest) + 1;

  void _change(List<Host> hosts, String text, {bool canUndo = false}) {
    ref.read(noticeProvider.notifier).state = (text: text, undo: canUndo ? _hosts : null);
    state = _sorted(hosts);
    unawaited(sync());
  }

  static List<Host> _sorted(List<Host> hosts) => [...hosts]..sort((a, b) => a.hostname.compareTo(b.hostname));

  /// One run at a time. Changes made during a run are applied right after it.
  Future<void> sync() {
    _changedWhileRunning = true;
    return _running ??= _syncLoop().whenComplete(() => _running = null);
  }

  Future<void> _syncLoop() async {
    final status = ref.read(syncStatusProvider.notifier);
    final store = ref.read(hostStoreProvider), engine = ref.read(engineProvider);
    status.state = const Syncing();
    SyncStatus result = const Synced();
    while (_changedWhileRunning) {
      _changedWhileRunning = false;
      final hosts = _hosts;
      try {
        await store.save(hosts);
        await engine.apply(hosts);
        result = const Synced();
      } catch (e) {
        result = SyncFailed(describeFailure(e));
      }
    }
    status.state = result;
  }
}

final hostsProvider = NotifierProvider<HostsNotifier, List<Host>?>(HostsNotifier.new);

typedef DevServer = ({bool answers, bool seesLocalhost});

/// The dev server behind a domain. Checked again every few seconds.
final devServerProvider = StreamProvider.autoDispose.family<DevServer, ({String domain, int port})>((ref, site) async* {
  var watching = true;
  ref.onDispose(() => watching = false);
  final engine = ref.watch(engineProvider);
  while (watching) {
    var answers = true;
    try {
      (await Socket.connect('localhost', site.port, timeout: const Duration(seconds: 1))).destroy();
    } on SocketException {
      answers = false;
    }
    yield (answers: answers, seesLocalhost: engine.seesLocalhost(site.domain, site.port));
    await Future<void>.delayed(const Duration(seconds: 3));
  }
});

final certificateTrustedProvider = FutureProvider<bool>((ref) {
  // Joined, so that switching a domain on or off does not check again.
  final domains = ref.watch(hostsProvider.select((hosts) => localDomains(hosts ?? const []).join(' ')));
  return ref.watch(certificatesProvider).isTrusted(domains.split(' '));
});

/// Opens an address in the default browser.
final openAddressProvider = Provider<Future<void> Function(String)>(
  (ref) =>
      (address) => Process.start('xdg-open', [address], mode: ProcessStartMode.detached),
);
