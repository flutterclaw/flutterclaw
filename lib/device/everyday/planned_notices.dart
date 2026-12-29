import 'dart:async';
import 'dart:convert';

import 'package:fc_client/fc_client.dart' show ChatRef, phoneMachineId;
import 'package:fc_core/fc_core.dart';
import 'package:fc_native/fc_native.dart';
import 'package:fc_phone/fc_phone.dart';

import '../../host/notices/notice_load.dart';
import '../permissions/guard.dart';

/// Reminders, which fc_native keeps and shows. What it has is what there is:
/// nothing is written down here.
final class PhonePlannedNotices implements PlannedNotices {
  PhonePlannedNotices(
    this._native, {
    required this._showsContent,
    required this._hiddenText,
    this._clock = const SystemClock(),
  });

  final Native _native;

  /// Whether notices may say what they are about.
  final bool Function() _showsContent;

  /// Says that there is news from an agent, and nothing more.
  final String Function(String agent) _hiddenText;
  final Clock _clock;
  final StreamController<void> _changes = StreamController.broadcast();

  /// An iPhone keeps 64 notices of an app, and some reminders need several.
  static const int most = 50;

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<List<PlannedNotice>> all() => guard('read the reminders', _read);

  Future<List<PlannedNotice>> _read() async =>
      [for (final kept in await _native.notices.reminders()) _notice(kept)]
        ..sort((a, b) => a.next.compareTo(b.next));

  @override
  Future<PlannedNotice> add(NoticePlan plan) => guard(
    'keep a reminder',
    () async {
      if ((plan.at == null) == (plan.time == null) ||
          (plan.time == null) != plan.weekdays.isEmpty) {
        throw const PhoneFailed(
          'A reminder needs either a moment, or a time and days.',
        );
      }
      if (await _native.notices.isTopicOff(NoticeTopic.reminders)) {
        throw const PhoneUnavailable(
          Obstacle.switchedOff,
          'The user has switched off the notifications for reminders. They can '
          'change that in the settings of the phone, under FlutterClaw.',
        );
      }
      if ((await _native.notices.reminders()).length >= most) {
        throw const PhoneFailed(
          'There are $most reminders already, and the phone keeps no more. '
          'Cancel some first.',
        );
      }
      final id = 'reminder:${randomHex(8)}';
      await _native.notices.remind(
        _spec(
          id: id,
          at: plan.at ?? _clock.now(),
          time: plan.time,
          weekdays: plan.weekdays,
          details: _Details(
            askedBy: plan.askedBy,
            title: plan.title,
            body: plan.body,
            isSilent: plan.isSilent,
            about: plan.about,
          ),
        ),
      );
      final kept = (await _read()).where((it) => it.id == id).firstOrNull;
      _changed();
      return kept ??
          (throw const PhoneFailed('The phone has not kept the reminder.'));
    },
  );

  @override
  Future<void> cancel(String id) => guard('cancel the reminder', () async {
    await _native.notices.forgetReminder(id);
    _changed();
  });

  @override
  Future<bool> areExact() =>
      guard('look at the reminders', _native.notices.areRemindersExact);

  @override
  Future<void> openExactSetting() => guard(
    'open the settings',
    () => _native.system.openSettings(NativeSettingsPage.app),
  );

  /// Writes the texts of all again: whether they may be seen has changed, or
  /// the language.
  Future<void> renew() => guard('renew the reminders', () async {
    for (final kept in await _native.notices.reminders()) {
      final details = _Details.decode(kept.details);
      if (details == null) continue;
      await _native.notices.remind(
        _spec(
          id: kept.id,
          at: DateTime.fromMillisecondsSinceEpoch(kept.atMillis),
          time: _timeOf(kept),
          weekdays: kept.weekdays.toSet(),
          details: details,
        ),
      );
    }
  });

  Future<void> close() => _changes.close();

  void _changed() {
    if (!_changes.isClosed) _changes.add(null);
  }

  ReminderSpec _spec({
    required String id,
    required DateTime at,
    required ClockTime? time,
    required Set<int> weekdays,
    required _Details details,
  }) {
    final hidden = _hiddenText(details.askedBy);
    final shown = _showsContent();
    return ReminderSpec(
      notice: NoticeSpec(
        id: id,
        topic: NoticeTopic.reminders,
        title: shown ? details.title : details.askedBy,
        body: shown ? details.body : hidden,
        hiddenText: hidden,
        buttons: const [],
        payload: details.load,
        isSilent: details.isSilent,
        atMillis: at.millisecondsSinceEpoch,
      ),
      atMillis: at.millisecondsSinceEpoch,
      hour: time?.hour,
      minute: time?.minute,
      weekdays: weekdays.toList()..sort(),
      details: details.encode(),
    );
  }

  static ClockTime? _timeOf(KeptReminder kept) => switch (kept) {
    KeptReminder(:final hour?, :final minute?) => ClockTime(hour, minute),
    _ => null,
  };

  static PlannedNotice _notice(KeptReminder kept) {
    final details = _Details.decode(kept.details);
    return PlannedNotice(
      id: kept.id,
      title: details?.title ?? kept.title,
      body: details?.body ?? kept.body,
      next: DateTime.fromMillisecondsSinceEpoch(kept.atMillis),
      askedBy: details?.askedBy,
      time: _timeOf(kept),
      weekdays: kept.weekdays.toSet(),
      about: details?.about,
    );
  }
}

/// What a reminder is about, also where its notice may not say it.
final class _Details {
  const _Details({
    required this.askedBy,
    required this.title,
    required this.body,
    required this.isSilent,
    required this.about,
  });

  final String askedBy;
  final String title;
  final String body;
  final bool isSilent;
  final NoticeSubject? about;

  /// Null for one from version 1 of the app.
  static _Details? decode(String text) {
    if (text.isEmpty) return null;
    final json = asJsonMap(jsonDecode(text));
    if (json == null) return null;
    final agentId = json.str('agent');
    final sessionId = json.str('session');
    return _Details(
      askedBy: json.str('by') ?? '',
      title: json.str('title') ?? '',
      body: json.str('body') ?? '',
      isSilent: json.flag('silent'),
      about: agentId == null || sessionId == null
          ? null
          : (agentId: agentId, sessionId: sessionId),
    );
  }

  String encode() => jsonEncode({
    'by': askedBy,
    'title': title,
    'body': body,
    'silent': isSilent,
    'agent': ?about?.agentId,
    'session': ?about?.sessionId,
  });

  /// What a tap opens.
  String get load {
    final about = this.about;
    if (about == null) return '';
    final chat = ChatRef(
      machineId: phoneMachineId,
      agentId: about.agentId,
      chatId: about.sessionId,
    );
    return NoticeLoad(place: NoticeLoad.placeOfChat(chat), chat: chat).encode();
  }
}
