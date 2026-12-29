import '../notices.g.dart';
import 'native_exception.dart';
import 'shared_events.dart';

/// Notifications, and tasks of agents on the lock screen.
abstract interface class NativeNotices {
  /// Broadcast. Answers the user gave while the app did not run come first.
  ///
  /// The phone keeps every [NoticePressed] on disk and gives it to the next
  /// process again, three times at most, until it hears [confirm].
  Stream<NoticeEvent> get events;

  /// The press with this [NoticePressed.receipt] is dealt with, whether it could
  /// be done or the user knows that it could not.
  Future<void> confirm(String receipt);

  /// Names the topics in the language of the user. Call it again after the
  /// language changed.
  Future<void> setTopics(List<NoticeTopicText> texts);

  Future<NoticePermission> permission();

  /// Asks the user, which the system allows once or twice.
  Future<NoticePermission> requestPermission();

  Future<bool> isTopicOff(NoticeTopic topic);

  /// Fails with [NativeErrorCode.permission] when notifications are off.
  Future<void> show(NoticeSpec notice);

  Future<void> dismiss(String id);

  Future<void> dismissThread(String threadId);

  Future<void> setBadge(int count);

  /// Lets the phone show a notice at its time, whether the app runs then or not.
  /// Fails with [NativeErrorCode.permission] when notifications are off.
  Future<void> remind(ReminderSpec reminder);

  /// Those that are still to come, in no order.
  Future<List<KeptReminder>> reminders();

  Future<void> forgetReminder(String id);

  /// Whether reminders come to the minute. Otherwise the system may be late.
  Future<bool> areRemindersExact();

  /// False when nobody can see it. The run goes on without it.
  Future<bool> showRun(RunSpec run);

  /// Shows the last state of a run for [linger] and removes it then.
  Future<void> endRun(RunSpec run, {Duration linger = Duration.zero});

  /// Removes what a process that died has left. Call it once at the start.
  Future<void> clearRuns();
}

final class PlatformNotices implements NativeNotices {
  PlatformNotices([NoticesHostApi? api]) : _api = api ?? NoticesHostApi();

  final NoticesHostApi _api;
  late final _events = SharedEvents(_api.events);

  @override
  Stream<NoticeEvent> get events => _events.stream;

  @override
  Future<void> confirm(String receipt) => wishing(() => _api.confirm(receipt));

  @override
  Future<void> setTopics(List<NoticeTopicText> texts) =>
      wishing(() => _api.setTopics(texts));

  @override
  Future<NoticePermission> permission() =>
      calling(_api.permission, absent: () => NoticePermission.denied);

  @override
  Future<NoticePermission> requestPermission() =>
      calling(_api.requestPermission, absent: () => NoticePermission.denied);

  @override
  Future<bool> isTopicOff(NoticeTopic topic) =>
      calling(() => _api.isTopicOff(topic), absent: () => false);

  @override
  Future<void> show(NoticeSpec notice) => calling(() => _api.show(notice));

  @override
  Future<void> dismiss(String id) => wishing(() => _api.dismiss(id));

  @override
  Future<void> dismissThread(String threadId) =>
      wishing(() => _api.dismissThread(threadId));

  @override
  Future<void> setBadge(int count) => wishing(() => _api.setBadge(count));

  @override
  Future<void> remind(ReminderSpec reminder) =>
      calling(() => _api.remind(reminder));

  @override
  Future<List<KeptReminder>> reminders() =>
      calling(_api.reminders, absent: () => const []);

  @override
  Future<void> forgetReminder(String id) =>
      wishing(() => _api.forgetReminder(id));

  @override
  Future<bool> areRemindersExact() =>
      calling(_api.areRemindersExact, absent: () => true);

  @override
  Future<bool> showRun(RunSpec run) =>
      calling(() => _api.showRun(run), absent: () => false);

  @override
  Future<void> endRun(RunSpec run, {Duration linger = Duration.zero}) =>
      wishing(() => _api.endRun(run, linger.inSeconds));

  @override
  Future<void> clearRuns() => wishing(_api.clearRuns);
}
