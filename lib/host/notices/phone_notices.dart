import 'dart:async';

import 'package:fc_client/fc_client.dart' show LiveValue;
import 'package:fc_native/fc_native.dart' as native;
import 'package:logging/logging.dart';

import '../../app/services/notices.dart';
import '../../words/words.dart';

final Logger _log = Logger('host.notices');

/// Whether the app may notify, and about what.
final class PhoneNotices implements Notices {
  PhoneNotices(
    this._notices, {
    required this._openSettings,
    required this._words,
    this._pill,
  });

  final native.NativeNotices _notices;
  final Future<void> Function(native.NativeSettingsPage page) _openSettings;
  final Words Function() _words;
  final native.NativePill? _pill;
  Future<NoticePermission>? _asking;

  /// "Not asked" until the phone has answered.
  @override
  final LiveValue<NoticePermission> permission = LiveValue(
    NoticePermission.notAsked,
  );

  /// Reads the permission again. The user can change it in the settings, which
  /// nobody is told about.
  Future<void> refresh() async {
    try {
      final now = await _notices.permission();
      if (_asking == null) permission.value = _of(now);
    } on native.NativeException catch (error) {
      _log.warning('The permission is not known: $error');
    }
  }

  /// Android has a switch for each of them.
  Future<void> nameTopics() async {
    final words = _words();
    native.NoticeTopicText topic(
      native.NoticeTopic topic,
      String name,
      String explanation,
    ) => native.NoticeTopicText(
      topic: topic,
      name: name,
      explanation: explanation,
    );
    try {
      await _notices.setTopics([
        topic(
          native.NoticeTopic.approvals,
          words.settingsNotifyNeedsYou,
          words.settingsNotifyNeedsYouText,
        ),
        topic(
          native.NoticeTopic.questions,
          words.noticeQuestions,
          words.settingsNotifyNeedsYouText,
        ),
        topic(
          native.NoticeTopic.replies,
          words.settingsNotifyReplies,
          words.settingsNotifyRepliesText,
        ),
        topic(
          native.NoticeTopic.routines,
          words.settingsNotifyRoutines,
          words.settingsNotifyRoutinesText,
        ),
        topic(
          native.NoticeTopic.reminders,
          words.settingsNotifyReminders,
          words.settingsNotifyRemindersText,
        ),
        topic(
          native.NoticeTopic.problems,
          words.settingsNotifyProblems,
          words.settingsNotifyProblemsText,
        ),
        topic(
          native.NoticeTopic.status,
          words.settingsNotifyStatus,
          words.settingsNotifyStatusText,
        ),
      ]);
    } on native.NativeException catch (error) {
      _log.warning('The topics have no names: $error');
    }
  }

  @override
  Future<NoticePermission> ask() =>
      _asking ??= _ask().whenComplete(() => _asking = null);

  Future<NoticePermission> _ask() async {
    try {
      return permission.value = _of(await _notices.requestPermission());
    } on native.NativeException catch (error) {
      _log.warning('Nobody could be asked: $error');
      return permission.value;
    }
  }

  @override
  Future<bool> isOff(NoticeSubject topic) async {
    try {
      for (final topic in topicsOf(topic)) {
        if (await _notices.isTopicOff(topic)) return true;
      }
    } on native.NativeException catch (error) {
      _log.warning('The topic is not known: $error');
    }
    return false;
  }

  static List<native.NoticeTopic> topicsOf(NoticeSubject subject) =>
      switch (subject) {
        NoticeSubject.needsYou => const [
          native.NoticeTopic.approvals,
          native.NoticeTopic.questions,
        ],
        NoticeSubject.replies => const [native.NoticeTopic.replies],
        NoticeSubject.routines => const [native.NoticeTopic.routines],
        NoticeSubject.problems => const [native.NoticeTopic.problems],
      };

  @override
  Future<bool?> mayShowAbove() async {
    try {
      return await _pill?.isAllowed();
    } on native.NativeException catch (error) {
      _log.warning('It is not known whether the pill may be shown: $error');
      return null;
    }
  }

  @override
  void openAboveSettings() => _open(native.NativeSettingsPage.aboveOthers);

  @override
  void openSystemSettings() => _open(native.NativeSettingsPage.notifications);

  void _open(native.NativeSettingsPage page) => unawaited(
    _openSettings(page).onError<native.NativeException>(
      (error, _) => _log.warning('The settings did not open: $error'),
    ),
  );

  void close() => permission.close();

  static NoticePermission _of(native.NoticePermission permission) =>
      switch (permission) {
        native.NoticePermission.granted => NoticePermission.granted,
        native.NoticePermission.denied => NoticePermission.denied,
        native.NoticePermission.notDetermined => NoticePermission.notAsked,
      };
}
