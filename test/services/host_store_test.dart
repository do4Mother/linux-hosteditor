import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hosteditor/models/host.dart';
import 'package:hosteditor/services/host_store.dart';

void main() {
  late Directory tmp;
  late HostStore store;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('host_store_');
    store = HostStore(path: '${tmp.path}/nested/hosts.json');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('a missing or blank file is an empty list', () async {
    expect(await store.load(), isEmpty);
    File(store.path)
      ..createSync(recursive: true)
      ..writeAsStringSync(' \n');
    expect(await store.load(), isEmpty);
  });

  test('saves and loads both kinds of host', () async {
    await store.save(const [
      Host.local(id: 1, hostname: 'a.test', port: 5173, active: true),
      Host.remote(id: 2, hostname: 'b.test', target: '127.0.0.1'),
    ]);
    final [a, b] = await store.load();
    expect((a.id, a.hostname, a.port, a.active), (1, 'a.test', 5173, true));
    expect((b.id, b.isLocal, b.target, b.active), (2, false, '127.0.0.1', false));
    expect(File('${store.path}.v1.bak').existsSync(), isFalse);
  });

  test('reads a version 1 file and keeps a copy of it', () async {
    Map<String, Object> old(int id, String target) =>
        {'id': id, 'hostname': 'h$id.test', 'target': target, 'env': 'dev', 'active': false, 'note': 'n', 'updated': 'x'};
    final raw = json.encode([old(1, '127.0.0.1'), old(2, '203.0.113.10')]);
    File(store.path)
      ..createSync(recursive: true)
      ..writeAsStringSync(raw);
    final [a, b] = await store.load();
    expect(a.port, 8080);
    expect((b.isLocal, b.target), (false, '203.0.113.10'));
    expect(File('${store.path}.v1.bak').readAsStringSync(), raw);
  });

  test('accepts real domains only', () {
    for (final ok in ['a.test', 'stg2.example.com']) {
      expect(isValidHostname(ok), isTrue, reason: ok);
    }
    for (final bad in ['', 'localhost', 'https://a.test', 'a.test:80', 'a b.test', '-a.test', 'a.test\nDNS:evil.com']) {
      expect(isValidHostname(bad), isFalse, reason: bad);
    }
  });
}
