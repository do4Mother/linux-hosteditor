import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Lays text out in the app's own fonts, so that overflow is found for real.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final (family, prefix) in [
    ('Atkinson Hyperlegible Next', 'AtkinsonHyperlegibleNext'),
    ('Atkinson Hyperlegible Mono', 'AtkinsonHyperlegibleMono'),
  ]) {
    final loader = FontLoader(family);
    for (final f in Directory('assets/fonts').listSync().whereType<File>()) {
      if (f.path.contains(prefix)) loader.addFont(f.readAsBytes().then(ByteData.sublistView));
    }
    await loader.load();
  }
  // The widget binding blocks sockets; the proxy tests need real ones.
  HttpOverrides.global = null;
  await testMain();
}
