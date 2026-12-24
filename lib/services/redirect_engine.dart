import 'dart:io';

import '../models/host.dart';
import 'certificates.dart';
import 'helper_client.dart';
import 'hosts_file_writer.dart';
import 'local_proxy.dart';

/// Makes the computer match the switches: proxy, ports 80 and 443, hosts file.
class RedirectEngine {
  final HelperClient helper;
  final LocalProxy proxy;
  final Certificates certificates;
  final String hostsPath;
  RedirectEngine({required this.helper, required this.proxy, required this.certificates, this.hostsPath = '/etc/hosts'});

  String? _certifiedNames;
  ProxyPorts? _ports;

  Future<void> apply(List<Host> hosts) async {
    final routes = {
      for (final h in hosts)
        if (h.active && h.isLocal) h.hostname: h.port!,
    };
    final rules = HostsFileWriter.render(hosts);

    // Nothing to do and nothing to undo: do not ask for a password.
    if (rules.isEmpty && !helper.isRunning && !await _hasLeftovers()) return;

    proxy.routes = routes;
    if (routes.isNotEmpty) {
      final names = localDomains(hosts);
      if (_ports == null || _certifiedNames != names.join(' ')) {
        _ports = await proxy.listen(await certificates.contextFor(names));
        _certifiedNames = names.join(' ');
      }
      await helper.forward(http: _ports!.http, https: _ports!.https);
    }
    await helper.apply(rules);
    if (routes.isEmpty && _ports != null) {
      _ports = null;
      await helper.unforward();
      await proxy.close();
    }
  }

  bool seesLocalhost(String domain, int port) => proxy.seesLocalhost(domain, port);

  Future<bool> _hasLeftovers() async {
    try {
      return HostsFileWriter.managedRules(await File(hostsPath).readAsString()).isNotEmpty;
    } on FileSystemException {
      return false;
    }
  }
}

/// The domains that need a certificate, on or off.
List<String> localDomains(List<Host> hosts) => [for (final h in hosts) if (h.isLocal) h.hostname]..sort();

/// What went wrong and what to do about it.
String describeFailure(Object error) => switch (error) {
  HelperError(code: 'port_unavailable', :final message) =>
    'Another program is using port $message. Stop it, then try again.',
  HelperError(code: 'helper_died') => 'The admin password was not accepted, so nothing was changed.',
  HelperError(code: 'timeout') => 'The admin password was not entered in time.',
  HelperError(code: 'helper_outdated') => 'An older hosteditor helper is installed. Install this version again.',
  HelperError(code: 'install_failed', :final message) => 'The admin helper could not be installed: $message',
  HelperError(:final message) => 'The admin helper reported: $message',
  CertificateError(:final message) => message,
  ProcessException(:final executable) => '$executable is not installed.',
  _ => '$error',
};
