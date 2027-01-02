import 'package:fc_core/fc_core.dart';

import 'package:meta/meta.dart';

import '../api/principal.dart';
import '../api/prompt.dart';
import '../api/runtime.dart';
import '../api/session.dart';
import '../kernel/kernel.dart';

/// How long the engine waits for things. Tests make them short.
@immutable
final class EngineTimings {
  const EngineTimings({
    this.emptyAnswerRetries = const [
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 4),
    ],
    this.leaseRetry = const Duration(seconds: 2),
    this.summarySilence = const Duration(seconds: 120),
    this.summaryTotal = const Duration(minutes: 10),
    this.memoryTotal = const Duration(seconds: 60),
    this.memoryGrace = const Duration(seconds: 10),
    this.titleTotal = const Duration(seconds: 30),
    this.callSilence = const Duration(seconds: 45),
    this.callPatience = const Duration(minutes: 10),
    this.networkPatience = const Duration(hours: 6),
    this.networkPatienceInMessenger = const Duration(hours: 24),
  });

  /// Pauses before a call is repeated because the model answered nothing.
  final List<Duration> emptyAnswerRetries;

  /// Pause after the system refused a work lease although the app is open.
  final Duration leaseRetry;

  /// How long a summary may produce nothing, and how long it may take.
  final Duration summarySilence;
  final Duration summaryTotal;

  /// How long the agent may think about what to remember before a summary, and
  /// how much of that when the summary is there already.
  final Duration memoryTotal;
  final Duration memoryGrace;
  final Duration titleTotal;

  /// How long the model of a voice call may leave a question unanswered before
  /// the answer is written instead.
  final Duration callSilence;

  /// How long nobody may say anything before a call ends by itself.
  final Duration callPatience;

  /// How long a turn waits for the network. Somebody in a messenger cannot ask
  /// the turn to go on and would have to write again.
  final Duration networkPatience;
  final Duration networkPatienceInMessenger;
}

/// Who goes first among the prompts of a session, and among sessions.
abstract final class PromptPriority {
  /// Work of subagents, which may wait for the user's.
  static const int subagent = -10;

  /// The next turn of a goal, which the agent has given itself.
  static const int ownWork = -5;
  static const int normal = 0;

  /// "Send now".
  static const int urgent = 10;

  /// A note for a turn that ended before it could read it.
  static const int returnedNote = 20;

  /// A waiting prompt the user picked. One picked later goes before it.
  static const int picked = 30;
}

/// Whether the answer to [prompt] goes to the messenger it came from. There it
/// is read, so it is nothing new in the app.
bool isAnsweredInMessenger(PromptSubmission prompt, {required Principal by}) =>
    (by.surface == Surface.directMessage || by.surface == Surface.group) &&
    prompt.deliver != null;

/// The turns, as the other parts of the engine see them. Implemented by the
/// scheduler, which is the kernel's prompt service.
abstract interface class TurnHost implements PromptService {
  EngineTimings get timings;

  /// What the running turn of a session has shown but not stored.
  LiveTurn? liveOf(String sessionId);

  /// Whether a turn runs in the session.
  bool isRunning(String sessionId);

  /// Runs [body] while no turn of the session can start. Refused with
  /// `session_busy` when one runs or somebody else holds the session.
  Future<T> holding<T>(String sessionId, Future<T> Function() body);

  /// Whether somebody rewrites the history of the session right now.
  bool isHeld(String sessionId);

  /// The sessions for which [isHeld] is true.
  Set<String> get held;

  /// Whether the prompts of the session wait until somebody writes again or
  /// lets them go on: after Stop, or because one of them could not be started.
  bool isQueueHeld(String sessionId);

  /// Replaces the older messages of an idle session by a summary. [onCommit]
  /// runs in the transaction that makes the change, and also when there was
  /// nothing to do, but not for a preview.
  Future<MutationReceipt> compactNow(
    String sessionId,
    CompactSession change, {
    void Function(MutationReceipt receipt)? onCommit,
  });

  /// Hands a note to the running turn, without asking who sent it. False when
  /// no turn can take it.
  bool addNote(
    String sessionId,
    String text, {
    required Principal by,
    String? submissionId,
  });

  /// Lets the running turn of a session end with what it has: no tool goes on,
  /// and the model answers once more.
  void endTime(String sessionId);

  /// Gives the place of a running turn among the sessions to others while it
  /// waits for something outside of the phone.
  void leavePlace(String sessionId);

  /// Returns when a turn that left its place has one again. Throws a
  /// [CancelledException] when it is stopped first.
  Future<void> takePlace(String sessionId);

  /// Announces the queue and the state of a session.
  void announce(String sessionId);

  /// Starts what can start. Call it after changing the queue.
  void poke();
}

extension EngineParts on Kernel {
  TurnHost get turns => prompts as TurnHost;

  /// `YYYYMMDD_HHMMSS_<8 hex>`, as in Hermes.
  String newSessionId() {
    String two(int value) => value.toString().padLeft(2, '0');
    final at = now;
    return '${at.year}${two(at.month)}${two(at.day)}_'
        '${two(at.hour)}${two(at.minute)}${two(at.second)}_${randomId(8)}';
  }

  /// [length] random hexadecimal digits.
  String randomId([int length = 32]) =>
      [for (var i = 0; i < length; i++) random.nextInt(16).toRadixString(16)]
          .join();
}
