import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hosteditor/models/host.dart';
import 'package:hosteditor/services/certificates.dart';
import 'package:hosteditor/services/helper_client.dart';
import 'package:hosteditor/services/local_proxy.dart';
import 'package:hosteditor/services/redirect_engine.dart';

class _Helper implements HelperClient {
  final calls = <String>[];
  @override
  bool get isRunning => calls.isNotEmpty;
  @override
  Future<void> apply(String body, {Duration timeout = Duration.zero}) async => calls.add('apply $body');
  @override
  Future<void> forward({required int http, required int https}) async => calls.add('forward');
  @override
  Future<void> unforward() async => calls.add('unforward');
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory tmp;
  late File hosts;
  late _Helper helper;
  late LocalProxy proxy;
  late RedirectEngine engine;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('engine_');
    hosts = File('${tmp.path}/hosts')..writeAsStringSync('# BEGIN hosteditor\n# END hosteditor\n');
    helper = _Helper();
    proxy = LocalProxy();
    engine = RedirectEngine(
      helper: helper,
      proxy: proxy,
      certificates: Certificates(dir: Directory('${tmp.path}/certs'), home: tmp.path),
      hostsPath: hosts.path,
    );
  });
  tearDown(() async {
    await proxy.close();
    tmp.deleteSync(recursive: true);
  });

  test('asks for nothing when everything is off', () async {
    await engine.apply(const [Host.local(id: 1, hostname: 'a.test')]);
    expect(helper.calls, isEmpty);
  });

  test('cleans rules left behind, for example by a power cut', () async {
    hosts.writeAsStringSync('# BEGIN hosteditor\n127.0.0.1\ta.test\n# END hosteditor\n');
    await engine.apply(const [Host.local(id: 1, hostname: 'a.test')]);
    expect(helper.calls, ['apply ']);
  });

  test('takes the ports before it redirects, and gives them back last', () async {
    await engine.apply(const [Host.local(id: 1, hostname: 'a.test', port: 3000, active: true)]);
    expect(proxy.routes, {'a.test': 3000});
    await engine.apply(const [Host.local(id: 1, hostname: 'a.test', port: 3000)]);
    expect(proxy.routes, isEmpty);
    expect(helper.calls, ['forward', 'apply 127.0.0.1\ta.test\n', 'apply ', 'unforward']);
  });

  test('another server needs no proxy', () async {
    await engine.apply(const [Host.remote(id: 1, hostname: 'a.test', target: '10.0.0.2', active: true)]);
    expect(helper.calls, ['apply 10.0.0.2\ta.test\n']);
  });
}
