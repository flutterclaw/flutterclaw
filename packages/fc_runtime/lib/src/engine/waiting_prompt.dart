import 'dart:async';
import 'dart:math';

import '../api/interaction.dart';
import '../api/principal.dart';

/// How a wait ended.
final class PromptOutcome {
  const PromptOutcome(this.by, {this.choice, this.answers = const {}});

  final PromptSettledBy by;
  final ApprovalChoice? choice;

  /// By question id. One that the user skipped is blank.
  final Map<String, String> answers;
}

/// A prompt somebody has to answer, and who waits for that.
final class WaitingPrompt {
  WaitingPrompt(this._prompt, {required this.asker});

  /// However long somebody takes over several questions: the turn keeps the
  /// phone awake meanwhile.
  static const Duration _longest = Duration(minutes: 30);

  OpenPrompt get prompt => _prompt;
  OpenPrompt _prompt;

  /// Whom the agent works for; for a subagent, the one its parent works for.
  final Principal asker;
  final Completer<PromptOutcome> outcome = Completer();

  /// Answers of a [ClarifyPrompt] that came before the last one, by question id.
  final Map<String, String> given = {};
  void Function()? removeCancel;
  bool isOver = false;
  bool hasNotice = false;
  Timer? _timer;
  void Function()? _onDeadline;

  /// Calls [onDeadline] when [patience] is over, unless [stopTimer] is faster.
  void startTimer(Duration patience, void Function() onDeadline) {
    _onDeadline = onDeadline;
    _timer = Timer(patience, onDeadline);
  }

  void stopTimer() => _timer?.cancel();

  /// Gives a question all of its [patience] again, from [now] on.
  void renew(DateTime now, Duration patience) {
    final prompt = _prompt;
    if (prompt is! ClarifyPrompt) return;
    final left = prompt.createdAt.add(_longest).difference(now);
    final time = Duration(
      microseconds: min(patience.inMicroseconds, left.inMicroseconds),
    );
    final deadline = now.add(time);
    if (!deadline.isAfter(prompt.deadline!)) return;
    _prompt = prompt.withDeadline(deadline);
    _timer?.cancel();
    _timer = Timer(time, _onDeadline!);
  }
}
