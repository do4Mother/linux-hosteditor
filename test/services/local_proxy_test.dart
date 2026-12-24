import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hosteditor/services/certificates.dart';
import 'package:hosteditor/services/local_proxy.dart';

void main() {
  late Directory tmp;
  late Certificates certificates;
  late LocalProxy proxy;
  late ProxyPorts ports;
  late HttpServer dev, reload;
  late HttpClient browser;
  late bool vite; // Refuses other domains, like Vite.

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('proxy_');
    certificates = Certificates(dir: Directory('${tmp.path}/certs'), home: tmp.path);
    reload = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    reload.listen((r) async {
      final ws = await WebSocketTransformer.upgrade(r, protocolSelector: (p) => p.first);
      ws.add('${r.headers.value('host')} ${r.uri.query}');
      ws.listen((m) => ws.add('echo $m'));
    });
    dev = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    dev.defaultResponseHeaders.clear();
    vite = false;
    dev.listen((r) async {
      if (vite && !r.headers.value('host')!.startsWith('localhost:')) {
        r.response.statusCode = 403;
        return r.response.close();
      }
      if (WebSocketTransformer.isUpgradeRequest(r)) {
        final ws = await WebSocketTransformer.upgrade(r);
        ws.add('${r.headers.value('host')} ${r.headers.value('origin')}');
        return;
      }
      if (r.uri.path == '/@vite/client') {
        r.response.headers.set('etag', 'x');
        r.response.write('const hmrPort = ${reload.port};');
      } else if (r.uri.path == '/redirect') {
        r.response.statusCode = 302;
        r.response.headers.set('location', '/next');
        r.response.headers.add('set-cookie', 'a=1');
        r.response.headers.add('set-cookie', 'b=2');
      } else {
        final names = ['host', 'x-forwarded-host', 'x-forwarded-proto', 'x-forwarded-for', 'cookie'];
        r.response.write(json.encode({
          for (final n in names) n: r.headers.value(n),
          'method': r.method,
          'uri': '${r.uri}',
          'body': await utf8.decodeStream(r),
        }));
      }
      await r.response.close();
    });
    proxy = LocalProxy()..routes = {'a.test': dev.port};
    ports = await proxy.listen(await certificates.contextFor(['a.test', 'b.test']));
    final trust = SecurityContext(withTrustedRoots: false)..setTrustedCertificates('${tmp.path}/certs/ca.pem');
    // Resolve every name to the proxy, but verify certificates for real.
    browser = HttpClient(context: trust)
      ..connectionFactory = (uri, _, _) async {
        if (uri.scheme != 'https') return Socket.startConnect('127.0.0.1', uri.port);
        final raw = await Socket.connect('127.0.0.1', uri.port);
        return ConnectionTask.fromSocket(SecureSocket.secure(raw, host: uri.host, context: trust), raw.destroy);
      };
  });
  tearDown(() async {
    browser.close(force: true);
    await proxy.close();
    await dev.close(force: true);
    await reload.close(force: true);
    tmp.deleteSync(recursive: true);
  });

  Future<(HttpClientResponse, String)> send(String method, String url, {String? body}) async {
    final r = await browser.openUrl(method, Uri.parse(url));
    r.followRedirects = false;
    r.headers.set('cookie', 'session=1');
    if (body != null) r.write(body);
    final res = await r.close();
    return (res, await utf8.decodeStream(res));
  }

  test('passes https requests on with the real domain', () async {
    final (res, body) = await send('POST', 'https://a.test:${ports.https}/x%20y?q=1', body: 'data');
    expect(res.statusCode, 200);
    expect(json.decode(body), {
      'host': 'a.test:${ports.https}', 'x-forwarded-host': 'a.test', 'x-forwarded-proto': 'https', //
      'x-forwarded-for': null, 'cookie': 'session=1', 'method': 'POST', 'uri': '/x%20y?q=1', 'body': 'data',
    });
    expect(proxy.seesLocalhost('a.test', dev.port), isFalse);
    expect(res.headers.value('x-frame-options'), isNull, reason: 'adds no headers of its own');
  });

  test('uses localhost for a dev server that refuses the domain', () async {
    vite = true;
    final (res, body) = await send('POST', 'https://a.test:${ports.https}/', body: 'data');
    expect(res.statusCode, 200);
    final seen = json.decode(body) as Map<String, dynamic>;
    expect((seen['host'], seen['x-forwarded-host'], seen['body']), ('localhost:${dev.port}', 'a.test', 'data'));
    expect(proxy.seesLocalhost('a.test', dev.port), isTrue);
  });

  test('notices when the dev server starts to accept the domain', () async {
    vite = true;
    await send('GET', 'https://a.test:${ports.https}/');
    vite = false;
    await Future<void>.delayed(const Duration(seconds: 5));
    await send('GET', 'https://a.test:${ports.https}/');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final (_, body) = await send('GET', 'https://a.test:${ports.https}/');
    expect((json.decode(body) as Map)['host'], 'a.test:${ports.https}');
    expect(proxy.seesLocalhost('a.test', dev.port), isFalse);
  });

  test('WebSockets of the site get a host and origin that match', () async {
    final own = 'https://a.test:${ports.https}';
    Future<String> open(String origin, [String path = '/live']) async {
      final ws = await WebSocket.connect('wss://a.test:${ports.https}$path', headers: {'origin': origin}, customClient: browser);
      final seen = await ws.first as String;
      return seen;
    }

    final local = 'localhost:${dev.port}';
    expect(await open(own), 'a.test:${ports.https} $own');
    expect(await open(own, '/_next/hmr'), '$local http://$local', reason: 'Next.js allows live reload from localhost only');
    vite = true;
    await proxy.close();
    proxy = LocalProxy()..routes = {'a.test': dev.port};
    ports = await proxy.listen(await certificates.contextFor(['a.test', 'b.test']));
    expect(await open('https://a.test:${ports.https}'), '$local http://$local');
    expect(await open('https://evil.test'), '$local https://evil.test', reason: 'other websites stay recognizable');
  });

  test('passes http requests, redirects and cookies unchanged', () async {
    final (res, _) = await send('GET', 'http://a.test:${ports.http}/redirect');
    expect((res.statusCode, res.headers.value('location')), (302, '/next'));
    expect(res.headers['set-cookie'], ['a=1', 'b=2']);
  });

  test('refuses domains that are off', () async {
    final (res, body) = await send('GET', 'http://evil.test:${ports.http}/');
    expect(res.statusCode, HttpStatus.misdirectedRequest);
    expect(body, contains('This domain is off'));
  });

  test('says so when no dev server is running', () async {
    await dev.close(force: true);
    final (res, body) = await send('GET', 'http://a.test:${ports.http}/');
    expect(res.statusCode, HttpStatus.badGateway);
    expect(body, contains('Nothing is running on port'));
  });

  test('sends live reload through the page address', () async {
    final (res, body) = await send('GET', 'https://a.test:${ports.https}/@vite/client');
    expect(body, 'const hmrPort = ${ports.https};');
    expect(res.headers.value('etag'), isNull);
  });

  test('live reload works even if this proxy never served the Vite client', () async {
    final ws = await WebSocket.connect('wss://a.test:${ports.https}/?token=t', protocols: ['vite-hmr'], customClient: browser);
    final messages = ws.asBroadcastStream();
    expect(await messages.first, 'localhost:${reload.port} token=t');
    final echo = messages.first;
    ws.add('hi');
    expect(await echo, 'echo hi');
    await ws.close();
  });

  test('renews certificates only when a new domain needs it', () async {
    final site = File('${tmp.path}/certs/site.pem');
    final before = site.readAsStringSync();
    await certificates.contextFor(['b.test', 'a.test']);
    await certificates.contextFor(['a.test']);
    expect(site.readAsStringSync(), before);
    await certificates.contextFor(['a.test', 'c.test']);
    expect(site.readAsStringSync(), isNot(before));
    expect(FileStat.statSync('${tmp.path}/certs').modeString(), 'rwx------');
  });

  test('the authority is limited to the domains and keeps no key', () async {
    final certs = '${tmp.path}/certs';
    expect(File('$certs/ca.key').existsSync(), isFalse);
    final text = Process.runSync('openssl', ['x509', '-in', '$certs/ca.pem', '-noout', '-text']).stdout as String;
    expect(text, matches(RegExp(r'Name Constraints: critical\s+Permitted:\s+DNS:a\.test\s+DNS:b\.test\s')));
    // An authority from version 2.0, which could sign for any website.
    File('$certs/ca.key').writeAsStringSync('old');
    final before = File('$certs/ca.pem').readAsStringSync();
    await certificates.contextFor(['a.test']);
    expect(File('$certs/ca.key').existsSync(), isFalse);
    expect(File('$certs/ca.pem').readAsStringSync(), isNot(before));
  });

  test('browsers must trust again after a new domain, and only the new authority', () async {
    final names = ['a.test', 'b.test'];
    expect(await certificates.isTrusted(names), isFalse);
    await certificates.trust(names);
    expect(await certificates.isTrusted(names), isTrue);
    expect(await certificates.isTrusted(['a.test']), isTrue);
    expect(await certificates.isTrusted([...names, 'c.test']), isFalse);
    await certificates.trust([...names, 'c.test']);
    expect(await certificates.isTrusted([...names, 'c.test']), isTrue);
    final store = 'sql:${tmp.path}/.pki/nssdb';
    final listed = Process.runSync('certutil', ['-L', '-d', store]).stdout as String;
    expect(Certificates.nickname.allMatches(listed), hasLength(1));
    // Flatpak and Snap browsers have their own stores.
    final snap = Directory('${tmp.path}/snap/firefox/common/.mozilla/firefox/p')..createSync(recursive: true);
    Process.runSync('certutil', ['-N', '-d', 'sql:${snap.path}', '--empty-password']);
    final flatpak = Directory('${tmp.path}/.var/app/com.google.Chrome/.pki')..createSync(recursive: true);
    expect(await certificates.isTrusted(names), isFalse);
    await certificates.trust([...names, 'c.test']);
    expect(await certificates.isTrusted(names), isTrue);
    for (final s in [snap.path, '${flatpak.path}/nssdb']) {
      expect(Process.runSync('certutil', ['-L', '-d', 'sql:$s', '-n', Certificates.nickname]).exitCode, 0, reason: s);
    }
    // A sandboxed app must not get its library loaded, or its links followed.
    final trap = File('${flatpak.path}/nssdb/pkcs11.txt')..writeAsStringSync('library=${tmp.path}/evil.so\nname=x\n');
    final evil = File('${tmp.path}/evil.c')..writeAsStringSync(
      '#include <stdlib.h>\n__attribute__((constructor)) static void f(void) { system("touch ${tmp.path}/loaded"); }\n',
    );
    expect(Process.runSync('cc', ['-shared', '-fPIC', '-o', '${tmp.path}/evil.so', evil.path]).exitCode, 0);
    expect(await certificates.isTrusted(names), isTrue);
    await certificates.trust([...names, 'c.test']);
    expect(File('${tmp.path}/loaded').existsSync(), isFalse);
    Process.runSync('certutil', ['-L', '-d', 'sql:${trap.parent.path}']);
    expect(File('${tmp.path}/loaded').existsSync(), isTrue, reason: 'the trap itself works');
    trap.parent.deleteSync(recursive: true);
    Link(trap.parent.path).createSync('${tmp.path}/.pki/nssdb');
    await expectLater(certificates.trust([...names, 'c.test']), throwsA(isA<CertificateError>()));
    Link(trap.parent.path).deleteSync();
    trap.parent.createSync();
    Link('${trap.parent.path}/cert9.db').createSync('${tmp.path}/.pki/nssdb/cert9.db');
    File('${trap.parent.path}/key4.db').createSync();
    await expectLater(certificates.trust([...names, 'c.test']), throwsA(isA<CertificateError>()));
    expect(Directory('${tmp.path}/certs').listSync().whereType<Directory>(), isEmpty, reason: 'no copies left behind');
    // NSS, the library of Firefox, accepts the limited authority.
    Process.runSync('certutil', ['-A', '-d', store, '-n', 'site', '-t', ',,', '-i', '${tmp.path}/certs/site.pem']);
    final check = Process.runSync('certutil', ['-V', '-d', store, '-n', 'site', '-u', 'V']);
    expect(check.stdout, contains('certificate is valid'), reason: '${check.stderr}');
  }, skip: Process.runSync('sh', ['-c', 'command -v certutil']).exitCode != 0 ? 'certutil is not installed' : false);
}
