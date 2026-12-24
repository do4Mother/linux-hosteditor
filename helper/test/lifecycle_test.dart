import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

void main() {
  late Directory tmp;
  late File hosts;
  late Process helper;
  late Stream<String> replies;
  late int httpPort, httpsPort;

  Future<int> freePort() async {
    final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = s.port;
    await s.close();
    return port;
  }

  Future<Map<String, dynamic>> send(Map<String, dynamic> msg) async {
    final reply = replies.first;
    helper.stdin.writeln(json.encode(msg));
    return json.decode(await reply) as Map<String, dynamic>;
  }

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('helper_life_');
    hosts = File('${tmp.path}/hosts')..writeAsStringSync('127.0.0.1 localhost\n');
    httpPort = await freePort();
    httpsPort = await freePort();
    helper = await Process.start(Platform.resolvedExecutable, ['bin/hosteditor_helper.dart'], environment: {
      'HOSTEDITOR_TARGET_HOSTS': hosts.path,
      'HOSTEDITOR_HTTP_PORT': '$httpPort',
      'HOSTEDITOR_HTTPS_PORT': '$httpsPort',
      'HOME': tmp.path,
    });
    replies = helper.stdout.transform(utf8.decoder).transform(const LineSplitter()).asBroadcastStream();
    expect((await send({'op': 'ping'}))['version'], startsWith('2.'));
    expect((await send({'op': 'apply', 'block': '127.0.0.1\ta.test\n'}))['ok'], isTrue);
    expect(hosts.readAsStringSync(), contains('a.test'));
  });
  tearDown(() {
    helper.kill(ProcessSignal.sigkill);
    tmp.deleteSync(recursive: true);
  });

  void expectClean() {
    expect(hosts.readAsStringSync(), isNot(contains('a.test')));
    expect(hosts.readAsStringSync(), startsWith('127.0.0.1 localhost\n'));
  }

  test('removes its rules when the app closes the pipe', () async {
    await helper.stdin.close();
    expect(await helper.exitCode, 0);
    expectClean();
  });

  test('removes its rules on SIGTERM', () async {
    helper.kill();
    expect(await helper.exitCode, 0);
    expectClean();
  });

  test('forwards a port, then releases it', () async {
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    upstream.listen((r) => (r.response..write('hello')).close());
    expect((await send({'op': 'forward', 'http': upstream.port, 'https': upstream.port}))['ok'], isTrue);
    final client = HttpClient();
    final res = await (await client.get('127.0.0.1', httpPort, '/')).close();
    expect(await utf8.decodeStream(res), 'hello');
    client.close(force: true);
    expect((await send({'op': 'unforward'}))['ok'], isTrue);
    await expectLater(Socket.connect('127.0.0.1', httpPort), throwsA(isA<SocketException>()));
    await upstream.close(force: true);
  });

  test('names the port that another program holds', () async {
    final other = await ServerSocket.bind(InternetAddress.loopbackIPv4, httpsPort);
    final r = await send({'op': 'forward', 'http': 20000, 'https': 20001});
    expect(r['code'], 'port_unavailable');
    expect(r['error'], '$httpsPort');
    await expectLater(Socket.connect('127.0.0.1', httpPort), throwsA(isA<SocketException>()));
    await other.close();
  });

  test('refuses a privileged target port', () async {
    expect((await send({'op': 'forward', 'http': 22, 'https': 20001}))['ok'], isFalse);
  });
}
