import 'dart:async';

import 'package:fc_native/fc_native.dart';
import 'package:fc_native/testing.dart';
import 'package:flutterclaw/host/secrets/secret_vault.dart';

/// The system of a phone that can take its time, and refuse.
final class SlowSystem implements NativeSystem {
  SlowSystem([FakeSystem? system]) : _system = system ?? FakeSystem();

  final FakeSystem _system;

  /// Calls wait for it.
  Completer<void>? gate;
  NativeException? refusal;

  /// Every lease that was asked for, renewals too.
  final List<NativeLease> requested = [];
  final List<(String, int, int)> reports = [];
  final List<DateTime?> alarms = [];

  Map<String, NativeLease> get leases => _system.leases;
  DateTime? get wake => _system.wake;
  NativeServiceTriggers? get triggers => _system.triggers;
  NativeServiceNotice? get service => _system.service;
  set service(NativeServiceNotice? value) => _system.service = value;

  void emit(SystemEvent event) => _system.emit(event);
  void expire(String leaseId) => _system.expire(leaseId);
  void stopServiceAs(NativeServiceStop by) => _system.stopServiceAs(by);

  Future<void> _wait() async {
    await gate?.future;
    if (refusal case final refusal?) throw refusal;
  }

  @override
  Stream<SystemEvent> get events => _system.events;

  @override
  Future<String?> storeCountry() => _system.storeCountry();

  @override
  Future<void> acquireLease(NativeLease lease) async {
    requested.add(lease);
    await _wait();
    await _system.acquireLease(lease);
  }

  @override
  Future<void> releaseLease(String leaseId) => _system.releaseLease(leaseId);

  @override
  Future<void> reportProgress(
    String leaseId, {
    required int done,
    required int total,
    String subtitle = '',
  }) async => reports.add((leaseId, done, total));

  @override
  Future<void> scheduleWake(DateTime? at) async {
    alarms.add(at);
    await _wait();
    await _system.scheduleWake(at);
  }

  @override
  Future<void> startService(NativeServiceNotice notice) async {
    await _wait();
    await _system.startService(notice);
  }

  @override
  Future<void> updateService(NativeServiceNotice notice) =>
      _system.updateService(notice);

  int serviceStops = 0;

  @override
  Future<void> stopService() {
    serviceStops++;
    return _system.stopService();
  }

  /// Each time the service was told how to go on.
  final List<NativeServiceUpkeep> upkeeps = [];

  @override
  Future<void> setServiceUpkeep(NativeServiceUpkeep upkeep) async =>
      upkeeps.add(upkeep);

  @override
  Future<void> setServiceTriggers(NativeServiceTriggers triggers) =>
      _system.setServiceTriggers(triggers);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The keychain of a phone that works.
final class MemoryVault implements SecretVault {
  final Map<String, String> _values = {};

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(
    String key,
    String value, {
    bool startsOver = false,
  }) async => _values[key] = value;

  @override
  Future<void> delete(String key, {bool startsOver = false}) async =>
      _values.remove(key);
}
