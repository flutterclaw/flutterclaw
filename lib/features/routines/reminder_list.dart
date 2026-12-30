import 'dart:async';

import 'package:fc_phone/fc_phone.dart';
import 'package:fc_runtime/fc_runtime.dart' show RunOnCron;
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import '../../local/this_phone.dart' show ChatReminder, ThisPhone;

final _log = Logger('routines');

/// The reminders that this phone keeps, as the list shows them. It reads them
/// again when one is set or cancelled, and when the user comes back: one may
/// have come in between.
///
/// One can come as a message in a chat, as a notification, or as both, and is one
/// in the list all the same.
final class ReminderList extends ChangeNotifier {
  ReminderList(this._phone, this._agents) {
    _listening = [
      _phone.plannedNotices.changes.listen((_) => read()),
      _phone.changes.listen((_) => read()),
      _agents.chatReminders.all.changes.listen((_) => read()),
    ];
    unawaited(read());
  }

  final Phone _phone;
  final ThisPhone _agents;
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
      final known = {for (final notice in found) notice.id};
      all = [
        ...found,
        for (final reminder in _agents.chatReminders.all.value)
          if (!known.contains(reminder.id)) _shown(reminder),
      ]..sort((a, b) => a.next.compareTo(b.next));
      areExact = isExact;
      notifyListeners();
    } on ParallelWaitError<Object?, Object?> catch (error) {
      _log.warning('The reminders are not known: ${error.runtimeType}');
    }
  }

  /// One that the phone does not show itself.
  PlannedNotice _shown(ChatReminder reminder) {
    final repeats = switch (reminder.schedule) {
      RunOnCron(:final expression) => _onDays.firstMatch(expression),
      _ => null,
    };
    final sessionId = reminder.sessionId;
    return PlannedNotice(
      id: reminder.id,
      title: reminder.title,
      body: reminder.body,
      next: reminder.nextAt.toLocal(),
      askedBy: _agents.agents.all.value
          .where((agent) => agent.id == reminder.agentId)
          .firstOrNull
          ?.name,
      time: repeats == null
          ? null
          : ClockTime(int.parse(repeats[2]!), int.parse(repeats[1]!)),
      weekdays: repeats == null
          ? const {}
          : repeats[3] == '*'
          ? const {1, 2, 3, 4, 5, 6, 7}
          : {
              for (final day in repeats[3]!.split(','))
                day == '0' ? 7 : int.parse(day),
            },
      about: sessionId == null
          ? null
          : (agentId: reminder.agentId, sessionId: sessionId),
    );
  }

  /// Minute, hour and days, as reminders have them.
  static final RegExp _onDays = RegExp(
    r'^(\d+) (\d+) \* \* (\*|[0-6](?:,[0-6])*)$',
  );

  /// The message goes first: when only one of the two can be taken away, the
  /// other is still in the list.
  Future<void> remove(PlannedNotice reminder) async {
    final id = reminder.id;
    final inChat = _agents.chatReminders;
    if (inChat.all.value.any((it) => it.id == id)) await inChat.forget(id);
    if (!id.startsWith(ChatReminder.chatOnly)) {
      await _phone.plannedNotices.cancel(id);
    }
  }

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
