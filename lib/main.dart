import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import 'providers/providers.dart';
import 'services/certificates.dart';
import 'services/helper_client.dart';
import 'services/helper_location.dart';
import 'services/host_store.dart';
import 'services/local_proxy.dart';
import 'services/redirect_engine.dart';
import 'widgets/host_editor_app.dart';

/// Held for as long as the app runs. The system releases it, also on a crash.
/// Nothing reads it, so without the pragma a release build drops the field, and
/// garbage collection then closes the file and frees the lock.
@pragma('vm:entry-point')
// ignore: unused_element
RandomAccessFile? _lock;

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();
  const options = WindowOptions(size: Size(1100, 760), minimumSize: Size(860, 560), center: true);
  windowManager.waitUntilReadyToShow(options, () async {
    await windowManager.show();
    await windowManager.focus();
  });

  final store = HostStore.defaultLocation();
  if (!await _isOnlyInstance('${store.path}.lock')) {
    runApp(const HostEditorApp(home: AlreadyOpen()));
    return;
  }

  final certificates = Certificates.defaultLocation(
    tools: bundledTools(Platform.environment, Platform.resolvedExecutable),
  );
  final engine = RedirectEngine(
    helper: HelperClient(processFactory: _startHelper),
    proxy: LocalProxy(),
    certificates: certificates,
    hostsPath: Platform.environment['HOSTEDITOR_TARGET_HOSTS'] ?? '/etc/hosts',
  );
  runApp(
    ProviderScope(
      overrides: [
        hostStoreProvider.overrideWithValue(store),
        certificatesProvider.overrideWithValue(certificates),
        engineProvider.overrideWithValue(engine),
      ],
      child: const HostEditorApp(),
    ),
  );
}

Future<bool> _isOnlyInstance(String path) async {
  await File(path).parent.create(recursive: true);
  final file = await File(path).open(mode: FileMode.append);
  try {
    _lock = await file.lock();
    return true;
  } on FileSystemException {
    await file.close();
    return false;
  }
}

Future<Process> _startHelper() async {
  final env = Platform.environment;
  final override = env['HOSTEDITOR_HELPER_PATH'];
  final bundled = bundledHelper(env, Platform.resolvedExecutable);
  // For development against a scratch hosts file: no root, no password.
  if (env['HOSTEDITOR_HELPER_DIRECT'] == '1') return Process.start(override ?? bundled ?? packagedHelper, const []);
  return Process.start('pkexec', [override ?? await locateHelper(bundled)]);
}
