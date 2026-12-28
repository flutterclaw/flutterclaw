import 'dart:async';

import 'package:fc_client/fc_client.dart';

import '../../local/this_phone.dart';

/// Shows the new name and face of an agent of this phone everywhere at once.
///
/// The pages change an agent at the phone itself, but most of them read the
/// agents from the list of its machine, which is only read when it connects.
/// The protocol has no message for a profile that changed.
final class FreshAgents {
  FreshAgents(this._fleet, PhoneAgents agents) {
    _news = agents.all.changes.listen((_) => unawaited(_refresh()));
  }

  final Fleet _fleet;
  late final StreamSubscription<Object?> _news;
  bool _isReading = false;
  bool _isOld = false;

  Future<void> _refresh() async {
    _isOld = true;
    if (_isReading) return;
    _isReading = true;
    // A list that was on its way may not know what has just changed.
    while (_isOld) {
      _isOld = false;
      try {
        await _fleet.find(phoneMachineId)?.agents.refresh();
      } on Trouble {
        // It reads the list by itself once it is connected.
      }
    }
    _isReading = false;
  }

  Future<void> close() => _news.cancel();
}
