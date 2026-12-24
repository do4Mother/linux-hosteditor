import 'dart:io';

import '../models/host.dart';

class CertificateError implements Exception {
  final String message;
  const CertificateError(this.message);
  @override
  String toString() => message;
}

/// A certificate authority that exists only on this computer, and the site
/// certificate it signs for the saved domains.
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
    final names = domains.where(isValidHostname).toSet().toList()..sort();
    await _ensureAuthority();
    final record = File(_path('site.names'));
    final fresh =
        await record.exists() &&
        await record.readAsString() == names.join('\n') &&
        DateTime.now().difference(await record.lastModified()).inDays < 300;
    if (!fresh) await _signSite(names, record);
    return SecurityContext()
      ..useCertificateChain(_path('site.pem'))
      ..usePrivateKey(_path('site.key'));
  }

  Future<void> _ensureAuthority() async {
    if (await File(_path('ca.pem')).exists() && await File(_path('ca.key')).exists()) return;
    await dir.create(recursive: true);
    await _run('chmod', ['700', dir.path]);
    await File(_path('ca.cnf')).writeAsString(
      '[req]\ndistinguished_name=dn\nx509_extensions=ext\nprompt=no\n[dn]\nCN=$nickname\n'
      '[ext]\nbasicConstraints=critical,CA:TRUE,pathlen:0\nkeyUsage=critical,keyCertSign,cRLSign\nsubjectKeyIdentifier=hash\n',
    );
    await _openssl([
      'req', '-x509', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:prime256v1', '-nodes', '-days', '3650', //
      '-config', _path('ca.cnf'), '-keyout', _path('ca.key'), '-out', _path('ca.pem'),
    ]);
  }

  Future<void> _signSite(List<String> names, File record) async {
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
    await record.writeAsString(names.join('\n'));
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

  Future<bool> isTrusted() async {
    final authority = File(_path('ca.pem'));
    if (!await authority.exists()) return false;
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

  Future<void> trust() async {
    await _ensureAuthority();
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
