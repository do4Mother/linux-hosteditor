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

  /// Folder with `certutil` and its libraries inside an AppImage, if any.
  final String? tools;
  Certificates({required this.dir, required this.home, this.tools});

  factory Certificates.defaultLocation({String? tools}) {
    final home = Platform.environment['HOME']!;
    return Certificates(
      dir: Directory(Platform.environment['HOSTEDITOR_CERT_DIR'] ?? '$home/.config/hosteditor/certs'),
      home: home,
      tools: tools,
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

  String get _sharedStore => '$home/.pki/nssdb';

  static const _firefoxFolders = ['.mozilla/firefox', '.config/mozilla/firefox', 'config/mozilla/firefox', '.librewolf', '.waterfox'];

  Future<List<String>> _firefoxProfiles(String base) async => [
    for (final folder in _firefoxFolders)
      if (await Directory('$base/$folder').exists())
        await for (final profile in Directory('$base/$folder').list())
          if (await File('${profile.path}/cert9.db').exists()) profile.path,
  ];

  /// Stores of browsers installed normally. The first may not exist yet.
  Future<List<String>> _browserStores() async => [_sharedStore, ...await _firefoxProfiles(home)];

  /// Stores of Flatpak and Snap browsers, with the folder each belongs to.
  Future<List<({String root, String store})>> _sandboxedStores() async => [
    for (final root in [for (final b in _flatpaks) '$home/.var/app/$b', for (final b in _snaps) '$home/snap/$b'])
      for (final base in [root, '$root/common', '$root/current'])
        if (await Directory(base).exists()) ...[
          if (await Directory('$base/.pki').exists()) (root: root, store: '$base/.pki/nssdb'),
          for (final profile in await _firefoxProfiles(base)) (root: root, store: profile),
        ],
  ];

  static const _flatpaks = [
    'org.mozilla.firefox', 'io.gitlab.librewolf-community', 'net.waterfox.waterfox', 'com.google.Chrome', 'com.google.ChromeDev', //
    'org.chromium.Chromium', 'io.github.ungoogled_software.ungoogled_chromium', 'com.microsoft.Edge', 'com.microsoft.EdgeDev',
    'com.brave.Browser', 'com.vivaldi.Vivaldi', 'com.opera.Opera',
  ];
  static const _snaps = ['firefox', 'chromium', 'brave', 'opera', 'vivaldi'];

  /// A sandboxed app controls everything in its store: pkcs11.txt can name a
  /// library that certutil loads, and links can point to files outside. So
  /// certutil gets a private copy of the databases alone. Staying in the folder
  /// while copying both ways keeps the app from swapping it in between.
  static const _sandboxScript = r'''
set -eu
op=$1 root=$(cd -P "$2" && pwd) store=$3 work=$4 name=$5 ca=$6 certutil=$7 libs=$8
enter() {
  cd -P "$1"
  case "$(pwd)/" in "$root"/*) ;; *) echo "$store leads out of $root" >&2; exit 1 ;; esac
}
nss() (
  cd "$work"
  if [ -n "$libs" ]; then export LD_LIBRARY_PATH="$libs"; fi
  exec "$certutil" "$@"
)
enter "$(dirname "$store")"
if [ "$op" = trust ]; then mkdir -p "$(basename "$store")"; fi
enter "$(basename "$store")"
if [ -e cert9.db ]; then
  cp -P cert9.db key4.db "$work/"
  for db in cert9.db key4.db; do
    if [ -L "$work/$db" ] || [ ! -f "$work/$db" ]; then echo "$store/$db is not a file" >&2; exit 1; fi
  done
elif [ "$op" = trust ]; then
  nss -N -d "sql:$work" --empty-password
else
  exit 1
fi
if [ "$op" = check ]; then
  nss -L -d "sql:$work" -n "$name" -a
  exit
fi
if [ -e key4.db ]; then cp "$work/key4.db" "$work/key4.before"; fi
nss -D -d "sql:$work" -n "$name" 2> /dev/null || true
nss -A -d "sql:$work" -n "$name" -t C,, -i "$ca"
if ! cmp -s "$work/key4.db" "$work/key4.before"; then mv -fT "$work/key4.db" key4.db; fi
mv -fT "$work/cert9.db" cert9.db
''';

  Future<ProcessResult> _runSandboxed(String op, ({String root, String store}) target) async {
    final work = await dir.createTemp('store.');
    try {
      return await Process.run('/bin/sh', [
        '-c', _sandboxScript, 'sh', op, target.root, target.store, work.absolute.path, nickname, //
        File(_path('ca.pem')).absolute.path, tools == null ? 'certutil' : '$tools/certutil', tools ?? '',
      ]);
    } finally {
      await work.delete(recursive: true);
    }
  }

  /// Whether every browser store accepts the certificate for [domains].
  Future<bool> isTrusted(Iterable<String> domains) async {
    final authority = File(_path('ca.pem'));
    if (!await _isCurrent(domains) || !await authority.exists()) return false;
    final wanted = _body(await authority.readAsString());
    final stores = await _browserStores();
    try {
      for (final store in stores) {
        final r = await _runCertutil(['-L', '-d', 'sql:$store', '-n', nickname, '-a']);
        if (r.exitCode != 0 || _body(r.stdout as String) != wanted) return false;
      }
      for (final target in await _sandboxedStores()) {
        final r = await _runSandboxed('check', target);
        if (r.exitCode != 0 || _body(r.stdout as String) != wanted) return false;
      }
    } on ProcessException {
      return false;
    }
    return true;
  }

  Future<void> trust(Iterable<String> domains) async {
    await _prepare(domains);
    final stores = await _browserStores();
    for (final store in stores) {
      if (!await File('$store/cert9.db').exists()) {
        await Directory(store).create(recursive: true);
        await _certutil(['-N', '-d', 'sql:$store', '--empty-password']);
      }
      // Replaces an authority left from an earlier installation, if any.
      await _runCertutil(['-D', '-d', 'sql:$store', '-n', nickname]);
      await _certutil(['-A', '-d', 'sql:$store', '-n', nickname, '-t', 'C,,', '-i', _path('ca.pem')]);
    }
    for (final target in await _sandboxedStores()) {
      await _check('certutil', () => _runSandboxed('trust', target));
    }
  }

  static String _body(String pem) => pem.replaceAll(RegExp(r'-----[^-]+-----|\s'), '');

  Future<ProcessResult> _runCertutil(List<String> args) => tools == null
      ? Process.run('certutil', args)
      : Process.run('$tools/certutil', args, environment: {'LD_LIBRARY_PATH': tools!});

  Future<void> _certutil(List<String> args) => _check(
    'certutil',
    () => _runCertutil(args),
    missing: 'certutil is not installed. Install the package nss (Arch), libnss3-tools (Debian, Ubuntu) or nss-tools (Fedora).',
  );
  Future<void> _openssl(List<String> args) => _run('openssl', args);
  Future<void> _run(String program, List<String> args) => _check(program, () => Process.run(program, args));

  Future<void> _check(String program, Future<ProcessResult> Function() run, {String? missing}) async {
    final ProcessResult result;
    try {
      result = await run();
    } on ProcessException {
      throw CertificateError(missing ?? '$program is not installed.');
    }
    if (result.exitCode != 0) throw CertificateError('$program failed: ${(result.stderr as String).trim()}');
  }
}
