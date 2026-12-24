import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hosteditor/models/host.dart';
import 'package:hosteditor/providers/providers.dart';
import 'package:hosteditor/services/helper_client.dart';
import 'package:hosteditor/widgets/host_editor_app.dart';

import 'fakes.dart';

const saved = [
  Host.local(id: 1, hostname: 'a.test', active: true),
  Host.local(id: 2, hostname: 'b.test'),
  Host.remote(id: 3, hostname: 'c.test', target: '10.0.0.2'),
];

void main() {
  late FakeStore store;
  late FakeEngine engine;
  late List<String> opened;

  Future<void> open(WidgetTester tester, {List<Host> hosts = saved, bool trusted = true, bool answers = true, bool seesLocalhost = false, Object? failure}) async {
    tester.view.physicalSize = const Size(860, 560); // The smallest window the app allows.
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    store = FakeStore(hosts);
    engine = FakeEngine()..failure = failure;
    opened = [];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          hostStoreProvider.overrideWithValue(store),
          engineProvider.overrideWithValue(engine),
          certificatesProvider.overrideWithValue(FakeCertificates(trusted: trusted)),
          devServerProvider.overrideWith((ref, site) => Stream.value((answers: answers, seesLocalhost: seesLocalhost))),
          openAddressProvider.overrideWithValue((address) async => opened.add(address)),
        ],
        child: const HostEditorApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows where each domain goes', (tester) async {
    await open(tester);
    expect(find.text('1 domain opens your local site'), findsOneWidget);
    expect(find.text('This computer, port 8080'), findsOneWidget);
    expect(find.text('Dev server is answering'), findsOneWidget);
    expect(find.text('Real site'), findsNWidgets(2));
  });

  testWidgets('switches, turns all off and undoes', (tester) async {
    await open(tester);
    await tester.tap(find.byType(Switch).at(2));
    await tester.pumpAndSettle();
    expect(find.text('Server 10.0.0.2'), findsOneWidget);
    expect(engine.applied.last, ['a.test', 'c.test']);
    await tester.tap(find.text('Turn all off'));
    await tester.pumpAndSettle();
    expect(find.text('No domain opens your local site'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(engine.applied.last, ['a.test', 'c.test']);
  });

  testWidgets('opens https for a local domain', (tester) async {
    await open(tester);
    await tester.tap(find.text('Open').first);
    expect(opened, ['https://a.test']);
  });

  testWidgets('adds a domain after pointing out mistakes', (tester) async {
    await open(tester);
    await tester.tap(find.text('Add domain'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('Domain')), 'https://x.test');
    await tester.tap(find.text('Add and turn on'));
    await tester.pumpAndSettle();
    expect(find.textContaining('without https://'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('Domain')), 'B.test');
    await tester.pumpAndSettle();
    expect(find.text('This domain is already in your list.'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('Domain')), 'X.test');
    await tester.enterText(find.byKey(const ValueKey('Dev server port')), '5173');
    await tester.tap(find.text('Add and turn on'));
    await tester.pumpAndSettle();
    final added = store.stored.last;
    expect((added.hostname, added.port, added.active), ('x.test', 5173, true));
  });

  testWidgets('edits to another server, and removes with undo', (tester) async {
    await open(tester);
    await tester.tap(find.text('Edit').at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Another server'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('Server IP address')), '10.1.1.1');
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(store.stored[1].target, '10.1.1.1');
    await tester.tap(find.text('Edit').at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(store.stored, hasLength(2));
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(store.stored, hasLength(3));
  });

  testWidgets('explains a failure and tries again', (tester) async {
    await open(tester, failure: const HelperError('443', 'port_unavailable'));
    expect(find.text('Another program is using port 443. Stop it, then try again.'), findsOneWidget);
    expect(find.text('Not applied'), findsOneWidget);
    engine.failure = null;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Try again'), findsNothing);
  });

  testWidgets('says when the dev server is not running', (tester) async {
    await open(tester, answers: false);
    expect(find.text('Nothing is running on port 8080. Start your dev server.'), findsOneWidget);
  });

  testWidgets('says when the dev server refuses the domain', (tester) async {
    await open(tester, seesLocalhost: true);
    expect(find.textContaining('it only accepts localhost'), findsOneWidget);
  });

  testWidgets('offers to trust the certificate once', (tester) async {
    await open(tester, trusted: false);
    await tester.tap(find.text('Trust certificate'));
    await tester.pumpAndSettle();
    expect(find.text('Trust certificate'), findsNothing);
    expect(find.textContaining('Restart your browser'), findsOneWidget);
  });

  testWidgets('starts empty, and Escape closes the dialog', (tester) async {
    await open(tester, hosts: const []);
    await tester.tap(find.text('Add your first domain'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('works from the keyboard', (tester) async {
    await open(tester);
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(engine.applied.last, isEmpty, reason: 'third stop is the first switch');
  });
}
