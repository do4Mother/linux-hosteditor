import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hosteditor/models/host.dart';
import 'package:hosteditor/providers/providers.dart';
import 'package:hosteditor/services/helper_client.dart';

import '../fakes.dart';

const a = Host.local(id: 1, hostname: 'a.test', active: true);
const b = Host.local(id: 2, hostname: 'b.test');

void main() {
  late FakeStore store;
  late FakeEngine engine;
  late ProviderContainer container;
  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 10));
  Future<void> start([List<Host> saved = const [b, a]]) async {
    store = FakeStore(saved);
    engine = FakeEngine();
    container = ProviderContainer(
      overrides: [hostStoreProvider.overrideWithValue(store), engineProvider.overrideWithValue(engine)],
    );
    addTearDown(container.dispose);
    container.read(hostsProvider);
    await settle();
  }

  HostsNotifier notifier() => container.read(hostsProvider.notifier);

  test('applies the saved switches when the app opens', () async {
    await start();
    expect(container.read(hostsProvider)!.map((h) => h.hostname), ['a.test', 'b.test']);
    expect(engine.applied, [['a.test']]);
    expect(container.read(syncStatusProvider), isA<Synced>());
  });

  test('a switch is saved and applied', () async {
    await start();
    notifier().toggle(b);
    await settle();
    expect(engine.applied.last, ['a.test', 'b.test']);
    expect(store.stored.every((h) => h.active), isTrue);
  });

  test('turning all off can be undone', () async {
    await start();
    notifier().turnAllOff();
    await settle();
    expect(engine.applied.last, isEmpty);
    notifier().undo();
    await settle();
    expect(engine.applied.last, ['a.test']);
    expect(container.read(noticeProvider)!.undo, isNull);
  });

  test('changes made while applying end with the latest state', () async {
    await start();
    engine.gate = Completer();
    notifier().toggle(b);
    await settle();
    notifier().turnAllOff();
    await settle();
    expect(engine.applied.last, ['a.test', 'b.test'], reason: 'one run at a time');
    engine.gate!.complete();
    await settle();
    expect(engine.applied.last, isEmpty);
    expect(container.read(syncStatusProvider), isA<Synced>());
  });

  test('a failure is explained, and trying again works', () async {
    await start();
    engine.failure = const HelperError('443', 'port_unavailable');
    notifier().toggle(b);
    await settle();
    final status = container.read(syncStatusProvider);
    expect((status as SyncFailed).reason, contains('port 443'));
    engine.failure = null;
    await notifier().sync();
    expect(container.read(syncStatusProvider), isA<Synced>());
  });
}
