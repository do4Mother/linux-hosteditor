import 'dart:io';

const _installed = '/usr/libexec/hosteditor-helper';

/// Where `pkexec` can find the helper. Root cannot read a mounted AppImage, so
/// there the helper is copied out first, at every start, to match this version.
Future<String> locateHelper(Map<String, String> env, String executable) async {
  final appDir = env['APPDIR'];
  // Any program started from another AppImage inherits APPDIR too.
  if (appDir == null || appDir.isEmpty || !executable.startsWith('$appDir/')) return _installed;

  final data = env['XDG_DATA_HOME'] ?? '';
  final dir = Directory('${data.startsWith('/') ? data : '${env['HOME']}/.local/share'}/hosteditor');
  await dir.create(recursive: true);
  final target = '${dir.path}/hosteditor-helper';
  // Renaming works even while an earlier helper is still running.
  final copy = await File('$appDir$_installed').copy('$target.new');
  final chmod = await Process.run('chmod', ['755', copy.path]);
  if (chmod.exitCode != 0) throw FileSystemException('could not make the helper executable', copy.path);
  await copy.rename(target);
  return target;
}
