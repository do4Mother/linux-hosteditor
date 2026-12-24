import 'dart:convert';
import 'dart:io';

import 'package:hosteditor_helper/atomic_writer.dart';
import 'package:hosteditor_helper/host_line_validator.dart';
import 'package:hosteditor_helper/marker_block.dart';
import 'package:hosteditor_helper/port_forwarder.dart';

const _version = '2.0.0';

Future<void> main() async {
  final targetPath = Platform.environment['HOSTEDITOR_TARGET_HOSTS'] ?? '/etc/hosts';
  final backupsDir = _resolveBackupsDir();
  if (!backupsDir.existsSync()) backupsDir.createSync(recursive: true);

  final writer = AtomicWriter(targetPath: targetPath, backupsDir: backupsDir);
  writer.cleanupStaleTmp();

  final forwarder = PortForwarder();
  final httpPort = _portFromEnv('HOSTEDITOR_HTTP_PORT', 80);
  final httpsPort = _portFromEnv('HOSTEDITOR_HTTPS_PORT', 443);

  // The rules live only as long as the app: empty the block when it goes away.
  Never shutDown() {
    try {
      final file = File(targetPath);
      final existing = file.existsSync() ? file.readAsStringSync() : '';
      if (MarkerBlock.body(existing).trim().isNotEmpty) {
        writer.write(MarkerBlock.replace(existing, ''));
      }
    } catch (e) {
      stderr.writeln('could not clean $targetPath: $e');
      exit(1);
    }
    exit(0);
  }

  for (final signal in [ProcessSignal.sigterm, ProcessSignal.sigint, ProcessSignal.sighup]) {
    signal.watch().listen((_) => shutDown());
  }

  await for (final line
      in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    if (line.trim().isEmpty) continue;
    Map<String, dynamic> req;
    try {
      req = json.decode(line) as Map<String, dynamic>;
    } catch (_) {
      stdout.writeln(json.encode({
        'ok': false,
        'error': 'invalid json',
        'code': 'bad_request',
      }));
      await stdout.flush();
      continue;
    }
    final op = req['op'];
    try {
      switch (op) {
        case 'ping':
          stdout.writeln(json.encode({'ok': true, 'version': _version}));
        case 'read':
          final content = File(targetPath).existsSync()
              ? File(targetPath).readAsStringSync()
              : '';
          stdout.writeln(json.encode({'ok': true, 'content': content}));
        case 'apply':
          final body = (req['block'] as String?) ?? '';
          final errors = HostLineValidator.validate(body);
          if (errors.isNotEmpty) {
            stdout.writeln(json.encode({
              'ok': false,
              'error': errors.join('; '),
              'code': 'validation_failed',
            }));
            break;
          }
          final existing = File(targetPath).existsSync()
              ? File(targetPath).readAsStringSync()
              : '';
          final next = MarkerBlock.replace(existing, body);
          final backup = writer.write(next);
          stdout.writeln(json.encode({'ok': true, 'backup': backup}));
        case 'forward':
          final http = req['http'], https = req['https'];
          if (http is! int || https is! int) {
            throw const FormatException('http and https must be port numbers');
          }
          for (final (listen, target) in [(httpPort, http), (httpsPort, https)]) {
            try {
              await forwarder.forward(listen, target);
            } on SocketException catch (e) {
              await forwarder.close();
              throw _PortError(listen, e);
            }
          }
          stdout.writeln(json.encode({'ok': true}));
        case 'unforward':
          await forwarder.close();
          stdout.writeln(json.encode({'ok': true}));
        case 'quit':
          stdout.writeln(json.encode({'ok': true}));
          await stdout.flush();
          shutDown();
        default:
          stdout.writeln(json.encode({
            'ok': false,
            'error': 'unknown op: $op',
            'code': 'bad_request',
          }));
      }
    } on _PortError catch (e) {
      stdout.writeln(json.encode({'ok': false, 'error': '${e.port}', 'code': 'port_unavailable'}));
    } catch (e) {
      stdout.writeln(json.encode({
        'ok': false,
        'error': '$e',
        'code': 'io_error',
      }));
    }
    try {
      await stdout.flush();
    } catch (_) {
      break;
    }
  }
  shutDown();
}

class _PortError implements Exception {
  final int port;
  final SocketException cause;
  const _PortError(this.port, this.cause);
}

int _portFromEnv(String name, int fallback) => int.tryParse(Platform.environment[name] ?? '') ?? fallback;

Directory _resolveBackupsDir() {
  final uidStr = Platform.environment['PKEXEC_UID'];
  if (uidStr != null) {
    try {
      final pw = File('/etc/passwd').readAsLinesSync();
      for (final line in pw) {
        final parts = line.split(':');
        if (parts.length >= 6 && parts[2] == uidStr) {
          return Directory('${parts[5]}/.config/hosteditor/backups');
        }
      }
    } catch (_) {}
  }
  final sudoUser = Platform.environment['SUDO_USER'];
  if (sudoUser != null) {
    return Directory('/home/$sudoUser/.config/hosteditor/backups');
  }
  // For tests / non-pkexec invocations, prefer HOME.
  final home = Platform.environment['HOME'];
  if (home != null) {
    return Directory('$home/.config/hosteditor/backups');
  }
  return Directory('/var/backups/hosteditor');
}
