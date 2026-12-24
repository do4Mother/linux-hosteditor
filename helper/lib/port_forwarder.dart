import 'dart:async';
import 'dart:io';

/// Copies bytes from a privileged loopback port to an unprivileged one.
/// It never interprets the traffic: the app does that without root.
class PortForwarder {
  final _servers = <int, ServerSocket>{};
  final _targets = <int, int>{};
  final _open = <Socket>{};

  Future<void> forward(int listenPort, int targetPort) async {
    if (targetPort < 1024 || targetPort > 65535) {
      throw ArgumentError('target port must be between 1024 and 65535');
    }
    _targets[listenPort] = targetPort;
    if (_servers.containsKey(listenPort)) return;
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, listenPort);
    _servers[listenPort] = server;
    server.listen((client) => _connect(client, listenPort));
  }

  Future<void> close() async {
    final servers = _servers.values.toList();
    _servers.clear();
    _targets.clear();
    for (final s in servers) {
      await s.close();
    }
    for (final s in _open.toList()) {
      s.destroy();
    }
  }

  Future<void> _connect(Socket client, int listenPort) async {
    final Socket upstream;
    try {
      upstream = await Socket.connect(InternetAddress.loopbackIPv4, _targets[listenPort]!);
    } catch (_) {
      client.destroy();
      return;
    }
    _open.addAll([client, upstream]);
    client.setOption(SocketOption.tcpNoDelay, true);
    upstream.setOption(SocketOption.tcpNoDelay, true);
    await Future.wait([_copy(client, upstream), _copy(upstream, client)]);
    client.destroy();
    upstream.destroy();
    _open.removeAll([client, upstream]);
  }

  Future<void> _copy(Socket from, Socket to) async {
    try {
      await to.addStream(from);
      await to.close();
    } catch (_) {
      from.destroy();
      to.destroy();
    }
  }
}
