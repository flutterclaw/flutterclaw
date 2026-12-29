import '../api/native_exception.dart';
import '../api/native_notices.dart';
import '../notices.g.dart';
import 'fake_events.dart';

final class FakeNotices implements NativeNotices {
  final _events = FakeEvents<NoticeEvent>();

  NoticePermission allowed = NoticePermission.granted;

  /// What the user says when asked.
  NoticePermission answer = NoticePermission.granted;
  final Set<NoticeTopic> silenced = {};

  /// Whether the phone can show runs.
  bool showsRuns = true;

  /// What is visible now, by id.
  final Map<String, NoticeSpec> shown = {};
  final Map<String, RunSpec> runs = {};

  /// The last state of every run that ended.
  final Map<String, RunSpec> endedRuns = {};
  List<NoticeTopicText> topics = const [];
  int badge = 0;

  /// What the phone keeps for later, by id. It never shows it by itself.
  final Map<String, ReminderSpec> kept = {};

  /// What version 1 left.
  final List<KeptReminder> left = [];
  bool isExact = true;
  int _presses = 0;

  /// The presses that nobody has dealt with yet, by receipt.
  final Map<String, NoticePressed> unconfirmed = {};

  /// The user taps a notice, which then goes away, or a run, which stays.
  void open(String id) {
    final payload = shown.remove(id)?.payload ?? runs[id]!.payload;
    _events.add(NoticeOpened(id: id, payload: payload));
  }

  /// The user presses a button of a notice or of a run.
  void press(String id, String buttonId, {String? text}) {
    final payload = shown.remove(id)?.payload ?? runs[id]!.payload;
    final receipt = 'press-${_presses++}';
    _events.add(
      unconfirmed[receipt] = NoticePressed(
        receipt: receipt,
        id: id,
        buttonId: buttonId,
        text: text,
        payload: payload,
      ),
    );
  }

  /// What the phone does when somebody listens again, such as after a restart.
  void giveAgain() => unconfirmed.values.toList().forEach(_events.add);

  /// The user swipes a run away.
  void hideRun(String id) {
    runs.remove(id);
    _events.add(RunHidden(id: id));
  }

  @override
  Stream<NoticeEvent> get events => _events.stream;

  @override
  Future<void> confirm(String receipt) async => unconfirmed.remove(receipt);

  @override
  Future<void> setTopics(List<NoticeTopicText> texts) async => topics = texts;

  @override
  Future<NoticePermission> permission() async => allowed;

  @override
  Future<NoticePermission> requestPermission() async {
    if (allowed == NoticePermission.notDetermined) allowed = answer;
    return allowed;
  }

  @override
  Future<bool> isTopicOff(NoticeTopic topic) async => silenced.contains(topic);

  @override
  Future<void> show(NoticeSpec notice) async {
    if (allowed != NoticePermission.granted) {
      throw const NativeException(NativeErrorCode.permission, 'Off');
    }
    shown[notice.id] = notice;
  }

  @override
  Future<void> dismiss(String id) async => shown.remove(id);

  @override
  Future<void> dismissThread(String threadId) async =>
      shown.removeWhere((_, notice) => notice.threadId == threadId);

  @override
  Future<void> setBadge(int count) async => badge = count;

  @override
  Future<void> remind(ReminderSpec reminder) async {
    if (allowed != NoticePermission.granted) {
      throw const NativeException(NativeErrorCode.permission, 'Off');
    }
    kept[reminder.notice.id] = reminder;
  }

  @override
  Future<List<KeptReminder>> reminders() async => [
    ...left,
    for (final MapEntry(key: id, value: it) in kept.entries)
      KeptReminder(
        id: id,
        title: it.notice.title,
        body: it.notice.body,
        atMillis: it.atMillis,
        hour: it.hour,
        minute: it.minute,
        weekdays: it.weekdays,
        details: it.details,
      ),
  ];

  @override
  Future<void> forgetReminder(String id) async {
    kept.remove(id);
    left.removeWhere((it) => it.id == id);
  }

  @override
  Future<bool> areRemindersExact() async => isExact;

  @override
  Future<bool> showRun(RunSpec run) async {
    if (!showsRuns || allowed != NoticePermission.granted) return false;
    runs[run.id] = run;
    return true;
  }

  @override
  Future<void> endRun(RunSpec run, {Duration linger = Duration.zero}) async {
    runs.remove(run.id);
    endedRuns[run.id] = run;
  }

  @override
  Future<void> clearRuns() async => runs.clear();
}
