import '../models/host.dart';

class HostsFileWriter {
  static final _block = RegExp(r'^# BEGIN hosteditor.*$([\s\S]*?)^# END hosteditor', multiLine: true);

  static String render(List<Host> hosts) => [
    for (final h in hosts)
      if (h.active) '${h.target}\t${h.hostname}\n',
  ].join();

  /// The rules hosteditor currently has in [hostsFile].
  static String managedRules(String hostsFile) => (_block.firstMatch(hostsFile)?.group(1) ?? '').trim();
}
