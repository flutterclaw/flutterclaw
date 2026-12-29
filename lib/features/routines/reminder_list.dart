import 'dart:async';

import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

final _log = Logger('routines');

/// The reminders that this phone keeps, as the list shows them. It reads them
/// again when one is set or cancelled, and when the user comes back: one may
/// have come in between.
final class ReminderList extends ChangeNotifier {
  ReminderList(this._phone) {
    _listening = [
      _phone.plannedNotices.changes.listen((_) => read()),
      _phone.changes.listen((_) => read()),
    ];
    unawaited(read());
  }

  final Phone _phone;
  late final List<StreamSubscription<void>> _listening;
  bool _isDisposed = false;

  /// The next one first.
  List<PlannedNotice> all = const [];

  /// Whether they come to the minute.
  bool areExact = true;

  Future<void> read() async {
    try {
      final (found, isExact) = await (
        _phone.plannedNotices.all(),
        _phone.plannedNotices.areExact(),
      ).wait;
      if (_isDisposed) return;
      all = found;
      areExact = isExact;
      notifyListeners();
    } on ParallelWaitError<Object?, Object?> catch (error) {
      _log.warning('The reminders are not known: ${error.runtimeType}');
    }
  }

  Future<void> remove(PlannedNotice reminder) =>
      _phone.plannedNotices.cancel(reminder.id);

  /// Leads to the switch of the system.
  Future<void> allowExact() => _phone.plannedNotices.openExactSetting();

  @override
  void dispose() {
    _isDisposed = true;
    for (final subscription in _listening) {
      unawaited(subscription.cancel());
    }
    super.dispose();
  }
}
