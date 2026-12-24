import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hosteditor/services/helper_location.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('helper_location_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('uses the installed helper outside an AppImage', () async {
    expect(await locateHelper({'HOME': tmp.path}, '/usr/lib/hosteditor/hosteditor'), '/usr/libexec/hosteditor-helper');
    expect(
      await locateHelper({'HOME': tmp.path, 'APPDIR': '/tmp/.mount_other'}, '/usr/lib/hosteditor/hosteditor'),
      '/usr/libexec/hosteditor-helper',
      reason: 'APPDIR belongs to another program',
    );
  });

  test('copies the helper out of an AppImage, replacing an older one', () async {
    final app = '${tmp.path}/mount';
    final inside = File('$app/usr/libexec/hosteditor-helper')..createSync(recursive: true);
    for (final version in ['one', 'two']) {
      inside.writeAsStringSync(version);
      final path = await locateHelper({'HOME': tmp.path, 'APPDIR': app}, '$app/usr/lib/hosteditor/hosteditor');
      expect(path, '${tmp.path}/.local/share/hosteditor/hosteditor-helper');
      expect(File(path).readAsStringSync(), version);
      expect(FileStat.statSync(path).modeString(), 'rwxr-xr-x');
    }
  });
}
