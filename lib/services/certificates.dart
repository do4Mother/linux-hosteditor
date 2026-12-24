import 'dart:io';

import '../models/host.dart';

class CertificateError implements Exception {
  final String message;
  const CertificateError(this.message);
  @override
  String toString() => message;
}

/// The site certificate for the saved domains, and the authority that browsers
/// trust for it. The authority is limited to those domains, and its key is
/// deleted once it has signed, so new domains need a new authority.
class Certificates {
  static const nickname = 'Hosteditor local authority';

  final Directory dir;
  final String home;
  Certificates({required this.dir, required this.home});

  factory Certificates.defaultLocation() {
    final home = Platform.environment['HOME']!;
    return Certificates(
      dir: Directory(Platform.environment['HOSTEDITOR_CERT_DIR'] ?? '$home/.config/hosteditor/certs'),
      home: home,
    );
  }

  String _path(String name) => '${dir.path}/$name';

  Future<SecurityContext> contextFor(Iterable<String> domains) async {
    await _prepare(domains);
    return SecurityContext()
      ..useCertificateChain(_path('site.pem'))
      ..usePrivateKey(_path('site.key'));
  }

  Future<void> _last = Future.value();

  /// Makes new certificates if the current ones do not cover [domains]. One run
  /// at a time, because the proxy and the trust button both need them.
  Future<void> _prepare(Iterable<String> domains) =>
      _last = _last.catchError((_) {}).then((_) => _renewUnlessCurrent(domains));

  Future<bool> _isCurrent(Iterable<String> domains) async {
    final record = File(_path('site.names'));
    // Versions before 2.1 kept a key that could sign for any website.
    if (!await record.exists() || await File(_path('ca.key')).exists()) return false;
    final covered = (await record.readAsString()).split('\n').toSet();
    return covered.containsAll(domains.where(isValidHostname)) &&
        DateTime.now().difference(await record.lastModified()).inDays < 300;
  }

  Future<void> _renewUnlessCurrent(Iterable<String> domains) async {
    if (await _isCurrent(domains)) return;
    final names = domains.where(isValidHostname).toSet().toList()..sort();
    final record = File(_path('site.names'));
    if (await record.exists()) await record.delete();
    await dir.create(recursive: true);
    await _run('chmod', ['700', dir.path]);
    try {
      await _createAuthority(names);
      await _signSite(names);
    } finally {
      // Without its key the authority can never sign anything else.
      final key = File(_path('ca.key'));
      if (await key.exists()) await key.delete();
    }
    await record.writeAsString(names.join('\n'));
  }

  Future<void> _createAuthority(List<String> names) async {
    await File(_path('ca.cnf')).writeAsString(
      '[req]\ndistinguished_name=dn\nx509_extensions=ext\nprompt=no\n[dn]\nCN=$nickname\n'
      '[ext]\nbasicConstraints=critical,CA:TRUE,pathlen:0\nkeyUsage=critical,keyCertSign,cRLSign\nsubjectKeyIdentifier=hash\n'
      'nameConstraints=critical,${names.map((n) => 'permitted;DNS:$n').join(',')}\n',
    );
    await _openssl([
      'req', '-x509', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:prime256v1', '-nodes', '-days', '397', //
      '-config', _path('ca.cnf'), '-keyout', _path('ca.key'), '-out', _path('ca.pem'),
    ]);
  }

  Future<void> _signSite(List<String> names) async {
    await File(_path('site.cnf')).writeAsString(
      '[req]\ndistinguished_name=dn\nprompt=no\n[dn]\nCN=Hosteditor\n'
      '[ext]\nbasicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=serverAuth\n'
      'authorityKeyIdentifier=keyid\nsubjectAltName=${names.map((n) => 'DNS:$n').join(',')}\n',
    );
    await _openssl([
      'req', '-new', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:prime256v1', '-nodes', //
      '-config', _path('site.cnf'), '-keyout', _path('site.key'), '-out', _path('site.csr'),
    ]);
    await _openssl([
      'x509', '-req', '-in', _path('site.csr'), '-CA', _path('ca.pem'), '-CAkey', _path('ca.key'), '-days', '397', //
      '-set_serial', '0x${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}',
      '-extfile', _path('site.cnf'), '-extensions', 'ext', '-out', _path('site.pem'),
    ]);
  }

  /// Certificate stores of Chrome (shared by Chromium browsers) and Firefox.
  Future<List<String>> _browserStores() async {
    final stores = <String>[];
    if (await File('$home/.pki/nssdb/cert9.db').exists()) stores.add('$home/.pki/nssdb');
    for (final root in ['$home/.mozilla/firefox', '$home/.config/mozilla/firefox']) {
      final profiles = Directory(root);
      if (!await profiles.exists()) continue;
      await for (final p in profiles.list()) {
        if (await File('${p.path}/cert9.db').exists()) stores.add(p.path);
      }
    }
    return stores;
  }

  /// Whether every browser store accepts the certificate for [domains].
  Future<bool> isTrusted(Iterable<String> domains) async {
    final authority = File(_path('ca.pem'));
    if (!await _isCurrent(domains) || !await authority.exists()) return false;
    final wanted = _body(await authority.readAsString());
    final stores = await _browserStores();
    try {
      for (final store in stores) {
        final r = await Process.run('certutil', ['-L', '-d', 'sql:$store', '-n', nickname, '-a']);
        if (r.exitCode != 0 || _body(r.stdout as String) != wanted) return false;
      }
    } on ProcessException {
      return false;
    }
    return stores.isNotEmpty;
  }

  Future<void> trust(Iterable<String> domains) async {
    await _prepare(domains);
    var stores = await _browserStores();
    if (stores.isEmpty) {
      final store = '$home/.pki/nssdb';
      await Directory(store).create(recursive: true);
      await _certutil(['-N', '-d', 'sql:$store', '--empty-password']);
      stores = [store];
    }
    for (final store in stores) {
      // Replaces an authority left from an earlier installation, if any.
      await Process.run('certutil', ['-D', '-d', 'sql:$store', '-n', nickname]);
      await _certutil(['-A', '-d', 'sql:$store', '-n', nickname, '-t', 'C,,', '-i', _path('ca.pem')]);
    }
  }

  static String _body(String pem) => pem.replaceAll(RegExp(r'-----[^-]+-----|\s'), '');

  Future<void> _openssl(List<String> args) => _run('openssl', args);
  Future<void> _certutil(List<String> args) => _run(
    'certutil',
    args,
    missing: 'certutil is not installed. Install the package nss (Arch), libnss3-tools (Debian, Ubuntu) or nss-tools (Fedora).',
  );

  Future<void> _run(String program, List<String> args, {String? missing}) async {
    final ProcessResult result;
    try {
      result = await Process.run(program, args);
    } on ProcessException {
      throw CertificateError(missing ?? '$program is not installed.');
    }
    if (result.exitCode != 0) throw CertificateError('$program failed: ${(result.stderr as String).trim()}');
  }
}
