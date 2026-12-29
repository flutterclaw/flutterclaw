// Notifications, and the task that runs right now. Generate with tool/gen_pigeon.sh.
import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'fc_native',
    dartOut: 'lib/src/notices.g.dart',
    kotlinOut: 'android/src/main/kotlin/ai/flutterclaw/fc_native/Notices.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'ai.flutterclaw.fc_native',
      errorClassName: 'NativeError',
      includeErrorClass: false,
    ),
    swiftOut: 'ios/fc_native/Sources/fc_native/Notices.g.swift',
    swiftOptions: SwiftOptions(
      errorClassName: 'NativeError',
      includeErrorClass: false,
    ),
  ),
)
/// What a notification is about. The user can silence each on its own.
enum NoticeTopic {
  approvals,
  questions,
  replies,
  routines,

  /// What goes on now: the service of Android and every run. It never makes a sound.
  status,

  /// Something failed or ended, such as a routine or a sign-in.
  problems,

  /// What the user wanted to be reminded of.
  reminders,
}

/// The words Android shows for a topic in its settings.
class NoticeTopicText {
  NoticeTopicText({
    required this.topic,
    required this.name,
    required this.explanation,
  });

  NoticeTopic topic;
  String name;
  String explanation;
}

class NoticeAgent {
  NoticeAgent({
    required this.id,
    required this.name,
    required this.orbColors,
    required this.color,
  });

  String id;
  String name;

  /// Three ARGB colors: the light side of its orb, the middle and the shadow side.
  /// The phone draws the orb itself, because Dart must not paint in the background.
  /// Null for an agent whose look is not known.
  List<int>? orbColors;

  /// ARGB.
  int color;
}

class NoticeButton {
  NoticeButton({
    required this.id,
    required this.label,
    required this.isDestructive,
    required this.needsUnlock,
    required this.replyHint,
    required this.opensApp,
  });

  String id;
  String label;
  bool isDestructive;

  /// Whether the phone must be unlocked first. True for everything that allows
  /// something.
  bool needsUnlock;

  /// Makes the button a text field with this hint.
  String? replyHint;

  /// Does nothing but what a tap on the notice does. For what has to be decided in the
  /// app.
  bool opensApp;
}

class NoticeSpec {
  NoticeSpec({
    required this.id,
    required this.topic,
    required this.threadId,
    required this.agent,
    required this.title,
    required this.body,
    required this.hiddenText,
    required this.buttons,
    required this.payload,
    required this.isSilent,
    required this.atMillis,
    required this.expiresInSeconds,
  });

  /// A later notice with the same id replaces this one.
  String id;
  NoticeTopic topic;

  /// Notices of one chat are grouped.
  String? threadId;

  /// Shown as the sender, as in a messenger.
  NoticeAgent? agent;
  String title;
  String body;

  /// Shown instead of [body] while the phone is locked and previews are hidden.
  String hiddenText;
  List<NoticeButton> buttons;

  /// Comes back with every event about this notice.
  String payload;
  bool isSilent;
  int atMillis;

  /// Removes the notice when nobody can answer it any more.
  int? expiresInSeconds;
}

/// A notice that the phone keeps and shows at its time, without Dart and without a
/// network, also after a restart. A later one with the same id replaces it.
class ReminderSpec {
  ReminderSpec({
    required this.notice,
    required this.atMillis,
    required this.hour,
    required this.minute,
    required this.weekdays,
    required this.details,
  });

  /// Only its texts, its payload and whether it is silent count.
  NoticeSpec notice;

  /// The moment of one that comes once. The phone works out those of the others.
  int atMillis;

  /// The time on the clock of the phone, wherever it is then. Null for one that comes
  /// once.
  int? hour;
  int? minute;

  /// Monday is 1. Every day has all seven. Empty for one that comes once.
  List<int> weekdays;

  /// Comes back with [KeptReminder.details]. The phone does not look at it.
  String details;
}

/// A reminder that is still to come.
class KeptReminder {
  KeptReminder({
    required this.id,
    required this.title,
    required this.body,
    required this.atMillis,
    required this.hour,
    required this.minute,
    required this.weekdays,
    required this.details,
  });

  String id;

  /// As the notice shows them.
  String title;
  String body;

  /// When it comes the next time.
  int atMillis;
  int? hour;
  int? minute;
  List<int> weekdays;

  /// Empty for one that version 1 of the app left.
  String details;
}

enum NoticePermission { granted, denied, notDetermined }

enum RunPhase { working, needsYou, done, failed }

/// One color for light and one for dark surfaces, ARGB.
class NoticeTint {
  NoticeTint({required this.light, required this.dark});

  int light;
  int dark;
}

/// A task of an agent as the lock screen shows it: a Live Activity on iOS, a
/// Live Update on Android.
class RunSpec {
  RunSpec({
    required this.id,
    required this.agent,
    required this.orbColors,
    required this.title,
    required this.step,
    required this.phase,
    required this.startedAtMillis,
    required this.stepsDone,
    required this.stepsTotal,
    required this.buttons,
    required this.payload,
    required this.tint,
  });

  String id;
  NoticeAgent agent;

  /// Three ARGB colors.
  List<int> orbColors;

  /// What the user asked for, shortened.
  String title;

  /// What happens now, or the question while [phase] is needsYou.
  String step;
  RunPhase phase;
  int startedAtMillis;

  /// Set when the agent follows a list of tasks.
  int? stepsDone;
  int? stepsTotal;
  List<NoticeButton> buttons;
  String payload;

  /// For the word and the symbol of [phase]: the color of the agent while it
  /// works, amber when it needs the user, green when done, red when it failed.
  NoticeTint tint;
}

@HostApi()
abstract class NoticesHostApi {
  /// Events that happen before Dart listens are kept and delivered first.
  Stream<NoticeEvent> events();

  /// The press with this [receipt] is dealt with. Until then it stays on disk and is
  /// given to whoever listens next, because the system can end the app at any moment.
  void confirm(String receipt);

  void setTopics(List<NoticeTopicText> texts);

  @async
  NoticePermission permission();

  @async
  NoticePermission requestPermission();

  /// Whether the user silenced [topic] in the system settings. Android only.
  bool isTopicOff(NoticeTopic topic);

  @async
  void show(NoticeSpec notice);

  void dismiss(String id);

  /// Removes all notices of one chat, also those that an earlier process showed.
  void dismissThread(String threadId);

  void setBadge(int count);

  @async
  void remind(ReminderSpec reminder);

  /// In no order.
  @async
  List<KeptReminder> reminders();

  @async
  void forgetReminder(String id);

  /// Whether reminders come to the minute. Otherwise the system may be late.
  bool areRemindersExact();

  /// Shows or updates a run. False when the system or the user does not allow
  /// it; the run then goes on without it.
  @async
  bool showRun(RunSpec run);

  /// Ends a run with its last state, which stays for [lingerSeconds].
  @async
  void endRun(RunSpec run, int lingerSeconds);

  /// Removes runs left over from a process that died.
  @async
  void clearRuns();
}

sealed class NoticeEvent {}

class NoticeOpened extends NoticeEvent {
  NoticeOpened(this.id, this.payload);

  String id;
  String payload;
}

class NoticePressed extends NoticeEvent {
  NoticePressed(this.receipt, this.id, this.buttonId, this.text, this.payload);

  /// Names this one press. The same can arrive several times until
  /// [NoticesHostApi.confirm].
  String receipt;

  /// Of the notice or the run.
  String id;
  String buttonId;

  /// What the user typed, for a button with a text field.
  String? text;
  String payload;
}

/// The user removed the live view of a run. It must not come back.
class RunHidden extends NoticeEvent {
  RunHidden(this.id);

  String id;
}
