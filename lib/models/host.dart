/// A domain and where it goes while it is on: a dev server [port] on this
/// computer, or another server's IP address in [target].
class Host {
  static const defaultPort = 8080;

  final int id;
  final String hostname;
  final String target;
  final int? port;
  final bool active;

  const Host.local({required this.id, required this.hostname, int this.port = defaultPort, this.active = false})
    : target = '127.0.0.1';
  const Host.remote({required this.id, required this.hostname, required this.target, this.active = false}) : port = null;

  bool get isLocal => port != null;

  Host withActive(bool active) => isLocal
      ? Host.local(id: id, hostname: hostname, port: port!, active: active)
      : Host.remote(id: id, hostname: hostname, target: target, active: active);

  Map<String, dynamic> toJson() => {'id': id, 'hostname': hostname, 'target': target, 'port': port, 'active': active};

  factory Host.fromJson(Map<String, dynamic> j) {
    final id = j['id'] as int, hostname = j['hostname'] as String, target = j['target'] as String;
    final active = j['active'] as bool;
    // Version 1 files have no port: a loopback target meant a local dev server.
    final port = j['port'] as int? ?? (!j.containsKey('port') && _loopback.contains(target) ? defaultPort : null);
    return port != null
        ? Host.local(id: id, hostname: hostname, port: port, active: active)
        : Host.remote(id: id, hostname: hostname, target: target, active: active);
  }

  static const _loopback = {'127.0.0.1', '::1', 'localhost'};
}

final _hostnamePattern = RegExp(r'^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z0-9]([a-z0-9-]*[a-z0-9])?$');

bool isValidHostname(String name) => name.length <= 253 && _hostnamePattern.hasMatch(name);
