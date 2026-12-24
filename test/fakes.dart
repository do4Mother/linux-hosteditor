import 'dart:async';

import 'package:hosteditor/models/host.dart';
import 'package:hosteditor/services/certificates.dart';
import 'package:hosteditor/services/host_store.dart';
import 'package:hosteditor/services/redirect_engine.dart';

class FakeStore implements HostStore {
  List<Host> stored;
  FakeStore([this.stored = const []]);
  @override
  String get path => '';
  @override
  Future<List<Host>> load() async => stored;
  @override
  Future<void> save(List<Host> hosts) async => stored = hosts;
}

class FakeEngine implements RedirectEngine {
  @override
  bool seesLocalhost(String domain, int port) => false;
  final applied = <List<String>>[];
  Object? failure;
  Completer<void>? gate;
  @override
  Future<void> apply(List<Host> hosts) async {
    applied.add([for (final h in hosts) if (h.active) h.hostname]);
    await gate?.future;
    if (failure != null) throw failure!;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeCertificates implements Certificates {
  bool trusted;
  FakeCertificates({this.trusted = true});
  @override
  Future<bool> isTrusted(Iterable<String> domains) async => trusted;
  @override
  Future<void> trust(Iterable<String> domains) async => trusted = true;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
