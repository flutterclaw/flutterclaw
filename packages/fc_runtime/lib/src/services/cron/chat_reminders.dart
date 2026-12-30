import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../../api/channel.dart';
import '../../api/chat_reminder.dart';
import '../../api/cron.dart';
import '../../api/event.dart';
import '../../api/prompt.dart';
import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import '../../kernel/zones.dart';
import '../delivery/owners_chat.dart';
import 'cron_clock.dart';
import 'schedule_times.dart';

final Logger _log = Logger('fc.cron');

/// Reminders that come as messages, next to the notifications of the phone.
///
/// They have the timer of the routines and the ledger of all messages, which
/// sends each once. A setting or an empty battery that holds routines back does
/// not hold these: they cost nothing, and the user relies on them.
final class ChatReminders {
  ChatReminders(this._kernel, {required this._onChanged});

  /// As many as the phone keeps.
  static const int most = 50;

  /// Later than this, the message says for when it was.
  static const Duration _late = Duration(minutes: 10);

  final Kernel _kernel;

  /// The next time may be another one.
  final void Function() _onChanged;

  ScheduleTimes get _times =>
      ScheduleTimes(phoneZone: _kernel.host.status.timeZone);

  DateTime? get nextAt => _kernel.store.chatReminders.nextAt();

  /// Keeps [reminder], also if the phone loses its power right after.
  void add(ChatReminder reminder) {
    if (_kernel.store.chatReminders.all().length >= most) {
      throw invalid('reminder', 'There are $most reminders already.');
    }
    _kernel.store.durable(() => _kernel.store.chatReminders.save(reminder));
    _changed(reminder);
  }

  /// Whether there was one.
  bool forget(String id) {
    final store = _kernel.store;
    final known = store.chatReminders.find(id);
    if (known == null) return false;
    store.durable(() => store.chatReminders.delete(id));
    _changed(known);
    return true;
  }

  void _changed(ChatReminder reminder) {
    _kernel.changed(Catalog.cron, agentId: reminder.agentId);
    _onChanged();
  }

  /// Hands what is due to the ledger. That it is due and that it is sent change
  /// together, so a crash neither loses nor repeats one. The notification of the
  /// phone does not depend on any of this.
  void sendDue() {
    final now = _kernel.now;
    final due = _due(now);
    if (due.isEmpty) return;
    for (final reminder in due) {
      _kernel.store.durable(() {
        final isWanted = _isWanted(reminder);
        _moveOn(reminder, now);
        if (!isWanted) return;
        _kernel.deliveries.enqueueNow(
          OutgoingMessage(
            target: reminder.target,
            text: _textOf(reminder, now),
            isSilent: reminder.isSilent,
            // The owner has asked for it in this very chat.
            isApproved: true,
          ),
          sessionId: reminder.sessionId,
        );
      });
      _kernel.changed(Catalog.cron, agentId: reminder.agentId);
    }
    _kernel.deliveries.flush();
  }

  /// Whether [reminder] can still go to its chat. If the chat is not the owner's
  /// any more, what they wanted to remember is no business of whoever reads it.
  /// One that repeats would be reported as not sent every day while the owner has
  /// the messenger off.
  bool _isWanted(ChatReminder reminder) {
    final channel = reminder.target.channel;
    final isOwners = _isOwners(reminder);
    final isOn =
        _kernel.config.snapshot.values
            .object('channels')
            ?.object(channel)
            ?.flag('enabled') ??
        false;
    if (isOwners && (isOn || reminder.schedule is RunOnce)) return true;
    _log.info(
      'A reminder was not sent on $channel: '
      '${isOwners ? 'it is off' : 'it is not the chat of the owner'}',
    );
    return false;
  }

  bool _isOwners(ChatReminder reminder) {
    final DeliveryTarget(:channel, :chatId) = reminder.target;
    final ids = idsOn(_kernel, channel);
    if (ids.contains(chatId)) return true;
    final session = switch (reminder.sessionId) {
      final id? => _kernel.store.sessions.find(id),
      null => null,
    };
    return session != null &&
        session.chatId == chatId &&
        isChatWith(_kernel, session, ids);
  }

  /// Brings those back that were planned by a clock that was ahead, as is done
  /// with routines.
  void correctForClock() {
    final now = _kernel.now;
    for (final reminder in _kernel.store.chatReminders.all()) {
      if (reminder.schedule is RunOnce) continue;
      final regular = _nextOf(reminder, now);
      if (!isPlannedTooLate(reminder.nextAt, regular)) continue;
      _kernel.store.chatReminders.save(reminder.comingAt(regular!));
      _kernel.changed(Catalog.cron, agentId: reminder.agentId);
    }
  }

  /// Leaves out what was due in a copy: it may have come where that was made.
  void skipPast() {
    final now = _kernel.now;
    _kernel.store.transaction(() {
      for (final reminder in _due(now)) {
        _moveOn(reminder, now);
      }
    });
  }

  List<ChatReminder> _due(DateTime now) => _kernel.store.chatReminders
      .all()
      .takeWhile((reminder) => !reminder.nextAt.isAfter(now))
      .toList();

  void _moveOn(ChatReminder reminder, DateTime now) {
    final next = _nextOf(reminder, now);
    final store = _kernel.store.chatReminders;
    next == null
        ? store.delete(reminder.id)
        : store.save(reminder.comingAt(next));
  }

  /// Null for one that comes this once, also because nobody can read its times.
  DateTime? _nextOf(ChatReminder reminder, DateTime now) {
    try {
      return _times.next(
        reminder.schedule,
        after: now,
        anchor: reminder.createdAt,
      );
    } on FormatException {
      return null;
    }
  }

  String _textOf(ChatReminder reminder, DateTime now) {
    final say = _kernel.say;
    final zone = zoneOrUtc(_kernel.host.status.timeZone);
    return [
      say('Reminder: {title}', {'title': reminder.title}),
      if (reminder.body.isNotEmpty) reminder.body,
      if (now.difference(reminder.nextAt) > _late)
        say('It was for {time}. The phone could not send it earlier.', {
          'time': say.moment(wallClock(reminder.nextAt, zone)),
        }),
    ].join('\n\n');
  }
}
