import 'dart:async';

import 'package:fc_client/fc_client.dart' show Live;

import '../../app/services/outside.dart';
import '../../app/state/preferences.dart' show Preference;

/// Tells the user, once, that the agents could not be reached for a while:
/// somebody may have waited for an answer, and a routine may have been late.
final class OutageNews {
  OutageNews({
    required this._outside,
    required this._isServed,
    required this._told,
    required this._tell,
  });

  final Outside _outside;

  /// Whether the service of Android runs.
  final Live<bool> _isServed;

  /// The beginning of the last one the user knows about.
  final Preference<String?> _told;
  final void Function(Outage outage) _tell;
  StreamSubscription<Object?>? _listening;

  void start() {
    _listening = _isServed.changes.listen((_) => unawaited(_look()));
    unawaited(_look());
  }

  Future<void> _look() async {
    if (!_isServed.value) return;
    final outage = (await _outside.serviceRun())?.outage;
    if (outage == null || _listening == null) return;
    final id = '${outage.from.millisecondsSinceEpoch}';
    if (id == _told.value) return;
    _told.value = id;
    _tell(outage);
  }

  Future<void> close() async {
    final listening = _listening;
    _listening = null;
    await listening?.cancel();
  }
}
