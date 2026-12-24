import 'dart:async';
import 'dart:convert';
import 'dart:io';

typedef ProxyPorts = ({int http, int https});

/// Passes requests for the domains in [routes] to dev servers on this
/// computer. The dev server sees the real domain in `Host`. Some, such as Vite,
/// refuse domains that their config does not list. Those get
/// `Host: localhost:<port>` instead, so that the site opens without editing it.
/// `X-Forwarded-Host` always has the real domain.
class LocalProxy {
  /// Domain to dev server port. Every other domain is refused, so that a
  /// website pointing its own name at 127.0.0.1 cannot read the dev server.
  Map<String, int> routes = const {};

  final _client = HttpClient()
    ..autoUncompress = false
    ..userAgent = null
    ..findProxy = ((_) => 'DIRECT');
  HttpServer? _http, _https;

  /// Whether a dev server refuses a domain, by domain and port.
  final _refusals = <(String, int), ({Future<bool> refused, DateTime at})>{};
  final _knownRefusals = <(String, int)>{};

  /// Whether the dev server gets `localhost` because it refused [domain]. Known
  /// once a page was opened.
  bool seesLocalhost(String domain, int port) => _knownRefusals.contains((domain, port));

  /// Vite's live reload port for each dev server port.
  final _reloadPorts = <int, int>{};

  static const _hopHeaders = {
    'connection', 'content-length', 'host', 'keep-alive', 'proxy-connection', 'te', 'trailer', 'transfer-encoding', 'upgrade', //
    // Set by the proxy, or left out on purpose: a site that counts its trusted
    // proxies from X-Forwarded-For would take the address as unknown.
    'x-forwarded-host', 'x-forwarded-proto', 'x-forwarded-for',
  };
  /// Next.js 16 and older versions. It blocks live reload for other domains.
  static final _nextReload = RegExp(r'/_next/(webpack-)?hmr$');
  static const _viteClient = '/@vite/client';
  static final _reloadPort = RegExp(r'const hmrPort = (\d+);');

  Future<ProxyPorts> listen(SecurityContext context) async {
    final old = _https;
    final http = _http ??= _serve(await HttpServer.bind(InternetAddress.loopbackIPv4, 0), 'http');
    final https = _https = _serve(await HttpServer.bindSecure(InternetAddress.loopbackIPv4, 0, context), 'https');
    if (old != null) unawaited(old.close());
    return (http: http.port, https: https.port);
  }

  Future<void> close() async {
    final servers = [_http, _https];
    _http = _https = null;
    for (final s in servers) {
      await s?.close(force: true);
    }
  }

  HttpServer _serve(HttpServer server, String scheme) {
    server.defaultResponseHeaders.clear();
    server.listen((request) async {
      try {
        await _handle(request, scheme);
      } catch (_) {
        // The browser or the dev server went away in the middle of a response.
        try {
          await request.response.close();
        } catch (_) {}
      }
    }, onError: (_) {});
    return server;
  }

  Future<void> _handle(HttpRequest request, String scheme) async {
    final domain = (request.headers.host ?? '').toLowerCase();
    final port = routes[domain];
    if (port == null) {
      return _page(request, HttpStatus.misdirectedRequest, 'This domain is off', 'Turn it on in Hosteditor, then reload.');
    }
    if (request.headers.value('upgrade')?.toLowerCase() == 'websocket') {
      return _webSocket(request, domain, port, scheme);
    }

    final isViteClient = request.uri.path == _viteClient;
    final HttpClientResponse upstream;
    try {
      final host = await _hostFor(request, domain, port);
      final out = await _client.open(request.method, 'localhost', port, request.uri.toString());
      out.followRedirects = false;
      out.headers.removeAll(HttpHeaders.acceptEncodingHeader);
      request.headers.forEach((name, values) {
        if (!_hopHeaders.contains(name)) out.headers.set(name, values);
      });
      _identify(out.headers.set, host, domain, scheme);
      if (isViteClient) {
        out.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
        out.headers.removeAll(HttpHeaders.ifNoneMatchHeader);
      }
      final chunked = request.headers.value(HttpHeaders.transferEncodingHeader) != null;
      out.contentLength = request.contentLength >= 0 ? request.contentLength : (chunked ? -1 : 0);
      await out.addStream(request);
      upstream = await out.close();
    } on SocketException {
      _refusals.remove((domain, port));
      return _page(request, HttpStatus.badGateway, 'Nothing is running on port $port', 'Start your dev server, then reload.');
    }

    final response = request.response;
    response.statusCode = upstream.statusCode;
    response.reasonPhrase = upstream.reasonPhrase;
    response.bufferOutput = false;
    upstream.headers.forEach((name, values) {
      if (!_hopHeaders.contains(name)) response.headers.set(name, values);
    });
    if (isViteClient && upstream.statusCode == HttpStatus.ok) {
      response.headers.removeAll(HttpHeaders.etagHeader);
      final pagePort = request.headers.port ?? (scheme == 'https' ? 443 : 80);
      final source = await utf8.decodeStream(upstream);
      _learnReloadPort(port, source);
      response.add(utf8.encode(source.replaceFirst(_reloadPort, 'const hmrPort = $pagePort;')));
    } else {
      await response.addStream(upstream);
    }
    await response.close();
  }

  Future<void> _webSocket(HttpRequest request, String domain, int port, String scheme) async {
    final isVite = (request.headers.value('sec-websocket-protocol') ?? '').startsWith('vite-');
    // Live reload belongs to the dev server, not to the site.
    final isLiveReload = isVite || _nextReload.hasMatch(request.uri.path);
    final target = isVite ? await _findReloadPort(port) : port;
    final Socket upstream;
    final String host;
    try {
      host = isLiveReload ? 'localhost:$target' : await _hostFor(request, domain, port);
      upstream = await Socket.connect('localhost', target);
    } on SocketException {
      return _page(request, HttpStatus.badGateway, 'Nothing is running on port $target', 'Start your dev server.');
    }
    final head = StringBuffer('GET ${request.uri} HTTP/1.1\r\n');
    void add(String name, Object value) => head.write('$name: $value\r\n');
    request.headers.forEach((name, values) {
      if (_hopHeaders.contains(name)) return;
      for (final value in values) {
        // A server that sees localhost also expects its own pages to come from
        // there. Pages of other websites keep their real origin.
        final isOwnPage = name == 'origin' && value == '$scheme://${request.headers.value('host')}';
        add(name, isOwnPage && host == 'localhost:$target' ? 'http://$host' : value);
      }
    });
    add('connection', 'Upgrade');
    add('upgrade', 'websocket');
    _identify(add, host, domain, scheme);
    upstream.write('$head\r\n');

    final browser = await request.response.detachSocket(writeHeaders: false);
    Future<void> copy(Socket from, Socket to) async {
      try {
        await to.addStream(from);
      } catch (_) {}
      from.destroy();
      to.destroy();
    }

    await Future.wait([copy(browser, upstream), copy(upstream, browser)]);
  }

  /// What to send as `Host`. An answer older than a few seconds is used once
  /// more while it is checked again, because the config may have changed.
  Future<String> _hostFor(HttpRequest request, String domain, int port) async {
    final key = (domain, port), own = request.headers.value('host')!;
    final known = _refusals[key];
    if (known == null || DateTime.now().difference(known.at).inSeconds >= 5) {
      final check = _refuses(own, port);
      _refusals[key] = (refused: check, at: DateTime.now());
      unawaited(
        check.then<void>(
          (refused) => refused ? _knownRefusals.add(key) : _knownRefusals.remove(key),
          onError: (_) => _refusals.remove(key),
        ),
      );
      if (known == null) return await check ? 'localhost:$port' : own;
    }
    return await known.refused ? 'localhost:$port' : own;
  }

  /// True if a request fails with [host] and works as localhost.
  Future<bool> _refuses(String host, int port) async {
    Future<bool> turnsAway(String host) async {
      final request = await _client.open('GET', 'localhost', port, '/favicon.ico');
      request
        ..followRedirects = false
        ..headers.set('host', host);
      final response = await request.close();
      await response.drain<void>();
      return const {400, 403, 421}.contains(response.statusCode);
    }

    return await turnsAway(host) && !await turnsAway('localhost:$port');
  }

  void _identify(void Function(String, Object) set, String host, String domain, String scheme) {
    set('host', host);
    set('x-forwarded-host', domain);
    set('x-forwarded-proto', scheme);
  }

  void _learnReloadPort(int port, String viteClient) {
    final match = _reloadPort.firstMatch(viteClient);
    _reloadPorts[port] = match == null ? port : int.parse(match[1]!);
  }

  /// A page can outlive the proxy that served its Vite client, so ask again.
  Future<int> _findReloadPort(int port) async {
    if (!_reloadPorts.containsKey(port)) {
      try {
        final response = await (await _client.get('localhost', port, _viteClient)).close();
        _learnReloadPort(port, await utf8.decodeStream(response));
      } catch (_) {}
    }
    return _reloadPorts[port] ?? port;
  }

  Future<void> _page(HttpRequest request, int status, String title, String body) async {
    final response = request.response..statusCode = status;
    response.headers
      ..contentType = ContentType.html
      ..set(HttpHeaders.cacheControlHeader, 'no-store');
    response.write(
      '<!doctype html><html lang="en"><meta name="viewport" content="width=device-width"><title>$title</title>'
      '<style>body{color-scheme:light dark;font:18px/1.5 system-ui;margin:15vh auto;max-width:32em;padding:0 24px}</style>'
      '<h1>$title</h1><p>$body</p></html>',
    );
    await response.close();
  }
}
