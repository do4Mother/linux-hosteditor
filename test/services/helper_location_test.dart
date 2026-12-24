import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hosteditor/services/helper_client.dart';
import 'package:hosteditor/services/helper_location.dart';

void main() {
  late Directory tmp;
  late File bundled;
  late String target;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('helper_location_');
    bundled = File('${tmp.path}/bundled')..writeAsStringSync('one');
    target = '${tmp.path}/system/hosteditor-helper';
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  // The real install script, without root.
  Future<String> locate({bool protected = true, List<String> asRoot = const ['env']}) => locateHelper(
    bundled.path,
    dirs: ['${tmp.path}/packaged', '${tmp.path}/system'],
    isProtected: (_) async => protected,
    asRoot: asRoot,
  );
  Matcher fails(String code) => throwsA(isA<HelperError>().having((e) => e.code, 'code', code));

  test('knows whether it runs from an AppImage', () async {
    expect(bundledHelper({'APPDIR': '/m'}, '/m/usr/lib/hosteditor/hosteditor'), '/m$packagedHelper');
    expect(bundledHelper({}, '/usr/lib/hosteditor/hosteditor'), isNull);
    expect(bundledHelper({'APPDIR': '/other'}, '/usr/lib/hosteditor/hosteditor'), isNull);
    expect(await locateHelper(null), packagedHelper);
  });

  test('installs the helper once, and again when it changes', () async {
    expect(await locate(), target);
    expect(File(target).readAsStringSync(), 'one');
    expect(FileStat.statSync(target).modeString(), 'rwxr-xr-x');
    expect(await locate(asRoot: ['false']), target, reason: 'already installed, so nothing runs as root');
    bundled.writeAsStringSync('two');
    await locate();
    expect(File(target).readAsStringSync(), 'two');
    expect(Directory('${tmp.path}/system').listSync(), hasLength(1), reason: 'no temporary files left');
  });

  test('uses a packaged helper that matches', () async {
    final packaged = File('${tmp.path}/packaged/hosteditor-helper')..createSync(recursive: true);
    packaged.writeAsStringSync('one');
    expect(await locate(asRoot: ['false']), packaged.path);
  });

  test('refuses a helper that others can change', () async {
    await expectLater(locate(protected: false), fails('install_failed'));
  });

  test('reports a closed password prompt and a failed install', () async {
    await expectLater(locate(asRoot: ['sh', '-c', 'exit 126']), fails('helper_died'));
    await expectLater(locate(asRoot: ['sh', '-c', 'exit 1']), fails('install_failed'));
  });

  test('the script keeps the old helper when the bytes are wrong', () async {
    await locate();
    final p = await Process.start('sh', ['-c', installScript, 'sh', '0' * 64, '${tmp.path}/system']);
    p.stdin.write('evil');
    await p.stdin.close();
    expect(await p.exitCode, isNot(0));
    expect(File(target).readAsStringSync(), 'one');
    expect(Directory('${tmp.path}/system').listSync(), hasLength(1));
  });

  test('only root may be able to change the file or its folders', () async {
    expect(await onlyRootCanChange('/bin/sh'), isTrue);
    expect(await onlyRootCanChange(bundled.path), isFalse);
  });
}
