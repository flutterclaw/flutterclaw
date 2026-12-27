import 'package:fc_llm/fc_llm.dart';

import '../api/host.dart';

/// Tells the model client what it needs to know about the phone.
final class HostEnvironment implements LlmEnvironment {
  const HostEnvironment(this._host);

  final HostServices _host;

  @override
  bool get isOnline => _host.status.isOnline;

  @override
  bool get isForeground => _host.status.isForeground;

  @override
  bool get isMetered => _host.status.isMetered;

  /// The status also changes with every percent of the battery, which is of no
  /// interest here.
  @override
  Stream<void> get changes {
    var last = _valuesOf(_host.status);
    return _host.statusChanges.where((status) {
      final now = _valuesOf(status);
      final hasChanged = now != last;
      last = now;
      return hasChanged;
    });
  }

  static (bool, bool, bool) _valuesOf(DeviceStatus status) =>
      (status.isOnline, status.isForeground, status.isMetered);
}
