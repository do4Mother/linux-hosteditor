import 'dart:async';
import 'dart:io';

import 'helper_client.dart';

const packagedHelper = '/usr/libexec/hosteditor-helper';
const _appImageHelperDir = '/usr/local/libexec';

/// Runs as root. The helper arrives on stdin, so no file that the user can
/// change takes part. Arguments: SHA-256 of the helper, folder to put it in.
const installScript = r'''
set -eu
umask 022
mkdir -p "$2"
new=$(mktemp "$2/.hosteditor-helper.XXXXXX")
trap 'rm -f "$new"' EXIT
cat > "$new"
echo "$1  $new" | sha256sum -c - > /dev/null
chmod 755 "$new"
mv -f "$new" "$2/hosteditor-helper"
''';

/// The helper inside the AppImage that [executable] runs from, if any.
String? bundledHelper(Map<String, String> env, String executable) => _bundled(env, executable, packagedHelper);

/// `certutil` and its libraries inside that AppImage, if any.
String? bundledTools(Map<String, String> env, String executable) => _bundled(env, executable, '/usr/lib/nss');

String? _bundled(Map<String, String> env, String executable, String path) {
  final appDir = env['APPDIR'];
  // Any program started from another AppImage inherits APPDIR too.
  if (appDir == null || appDir.isEmpty || !executable.startsWith('$appDir/')) return null;
  return '$appDir$path';
}

/// A helper that is safe to run as root. Root cannot read a mounted AppImage,
/// so there the [bundled] one is installed first, unless it already is.
Future<String> locateHelper(
  String? bundled, {
  List<String> dirs = const ['/usr/libexec', _appImageHelperDir],
  Future<bool> Function(String path) isProtected = onlyRootCanChange,
  List<String> asRoot = const ['pkexec'],
}) async {
  if (bundled == null) return packagedHelper;
  final digest = await _sha256(bundled);

  Future<bool> usable(String path) async =>
      await File(path).exists() && await isProtected(path) && await _sha256(path) == digest;

  for (final dir in dirs) {
    if (await usable('$dir/hosteditor-helper')) return '$dir/hosteditor-helper';
  }

  final [program, ...args] = [...asRoot, '/bin/sh', '-c', installScript, 'sh', digest, dirs.last];
  final install = await Process.start(program, args);
  final errors = install.stderr.transform(systemEncoding.decoder).join();
  unawaited(install.stdout.drain<void>());
  try {
    await install.stdin.addStream(File(bundled).openRead());
    await install.stdin.close();
  } on IOException {
    // It stopped reading. The exit code says why.
  }
  final exitCode = await install.exitCode;
  // pkexec: 126 is a closed password prompt, 127 a refused one.
  if (exitCode == 126 || exitCode == 127) throw const HelperError('not authorized', 'helper_died');
  final target = '${dirs.last}/hosteditor-helper';
  if (exitCode != 0) throw HelperError((await errors).trim(), 'install_failed');
  if (!await usable(target)) throw HelperError('$target can be changed by other users', 'install_failed');
  return target;
}

/// True if [path] and every folder above it belong to root and nobody else may
/// write to them.
Future<bool> onlyRootCanChange(String path) async {
  final parts = [await File(path).resolveSymbolicLinks()];
  while (parts.last != '/') {
    parts.add(File(parts.last).parent.path);
  }
  final result = await Process.run('stat', ['-c', '%u %a', ...parts]);
  if (result.exitCode != 0) return false;
  return (result.stdout as String).trim().split('\n').every((line) {
    final [owner, mode] = line.split(' ');
    return owner == '0' && int.parse(mode, radix: 8) & 0x12 == 0; // 0x12 is octal 022.
  });
}

Future<String> _sha256(String path) async {
  final result = await Process.run('sha256sum', [path]);
  if (result.exitCode != 0) throw HelperError((result.stderr as String).trim(), 'install_failed');
  return (result.stdout as String).split(' ').first;
}
