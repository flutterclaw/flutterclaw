import 'dart:async';

import '../api/event.dart';
import '../api/host.dart';
import '../kernel/kernel.dart';

/// Notices what happens on the phone that matters to servers.
final class McpWatch {
  McpWatch(
    this._kernel, {
    required this._hasLinux,
    required this._onConfig,
    required this._onLinux,
    required this._onOnline,
    required this._onRest,
  });

  final Kernel _kernel;
  final bool Function() _hasLinux;
  final void Function() _onConfig;

  /// Linux can be used now, or not any more.
  final void Function(bool isReady) _onLinux;
  final void Function() _onOnline;

  /// The phone is on its battery, with nobody looking and nothing to do, so it
  /// is about to sleep. No timer runs then.
  final void Function() _onRest;

  StreamSubscription<DeviceStatus>? _status;
  StreamSubscription<RuntimeEvent>? _events;
  bool _wasOnline = true;
  bool _hadLinux = false;
  final Set<String> _turns = {};

  void start() {
    _wasOnline = _kernel.host.status.isOnline;
    _hadLinux = _hasLinux();
    _status ??= _kernel.host.statusChanges.listen(_onStatus);
    _events ??= _kernel.events.stream.listen((event) {
      switch (event) {
        case CatalogChanged(catalog: Catalog.config):
          _onConfig();
        case TurnStarted(:final turnId):
          _turns.add(turnId);
        case TurnCompleted(:final turnId):
          if (_turns.remove(turnId)) _maybeRest();
        default:
      }
    });
  }

  Future<void> stop() async {
    await _status?.cancel();
    _status = null;
    await _events?.cancel();
    _events = null;
  }

  void _onStatus(DeviceStatus status) {
    if (status.isOnline && !_wasOnline) _onOnline();
    _wasOnline = status.isOnline;
    final hasLinux = _hasLinux();
    if (hasLinux != _hadLinux) {
      _hadLinux = hasLinux;
      _onLinux(hasLinux);
    }
    _maybeRest();
  }

  void _maybeRest() {
    final status = _kernel.host.status;
    if (_turns.isEmpty && !status.isForeground && status.isCharging == false) {
      _onRest();
    }
  }
}
