// Notifications, and the task that runs right now. Generate with tool/gen_pigeon.sh.
import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'fc_native',
    dartOut: 'lib/src/notices.g.dart',
    kotlinOut: 'android/src/main/kotlin/ai/flutterclaw/fc_native/Notices.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'ai.flutterclaw.fc_native',
      errorClassName: 'NoticesError',
      includeErrorClass: false,
    ),
    swiftOut: 'ios/fc_native/Sources/fc_native/Notices.g.swift',
    swiftOptions: SwiftOptions(
      errorClassName: 'NoticesError',
      includeErrorClass: false,
    ),
  ),
)
/// What a notification is about. The user can silence each on its own.
enum NoticeTopic { approvals, questions, replies, routines, status }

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
    required this.avatarPng,
    required this.color,
  });

  String id;
  String name;
  Uint8List? avatarPng;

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
  });

  String id;
  String label;
  bool isDestructive;

  /// Whether the phone must be unlocked first. True for everything that allows
  /// something.
  bool needsUnlock;

  /// Makes the button a text field with this hint.
  String? replyHint;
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

enum NoticePermission { granted, denied, notDetermined }

enum RunPhase { working, needsYou, done, failed }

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
}

@HostApi()
abstract class NoticesHostApi {
  /// Events that happen before Dart listens are kept and delivered first.
  Stream<NoticeEvent> events();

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

  void dismissThread(String threadId);

  void setBadge(int count);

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
  NoticePressed(this.id, this.buttonId, this.text, this.payload);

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
