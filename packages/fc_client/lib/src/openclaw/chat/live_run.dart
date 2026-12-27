import 'package:fc_openclaw/fc_openclaw.dart';

import '../../api/live_text.dart';

/// What a run that is watched has shown so far, beyond the transcript.
final class LiveRun {
  LiveRun(this.state);

  RunState state;

  /// Text that the answer started with and that now belongs to the work.
  String stale = '';

  /// Texts that the agent said before it went on, in order.
  final List<String> interims = [];

  /// Tool calls that have been shown.
  final Set<String> seen = {};

  /// Tool calls that reported their end.
  final Set<String> finished = {};

  /// The answer while it is being written.
  LiveText? reply;

  /// The stretch of reasoning that is being written, and its place.
  LiveText? thought;
  int? thoughtAt;

  bool get isActive => !state.isOver;

  /// The part of the text of the run that is the answer being written.
  String get visibleText {
    final text = state.text;
    if (stale.isEmpty || !text.startsWith(stale)) return text;
    return text.substring(stale.length);
  }

  /// What was written so far is not the answer: the agent goes on working.
  void demoteText() {
    final text = visibleText.trim();
    if (text.isNotEmpty && !interims.contains(text)) interims.add(text);
    stale = state.text;
    finishReply();
  }

  /// Shows [whole] in the reply that is being written, making one if needed.
  LiveText showReply(String whole) {
    final reply = this.reply ??= LiveText(whole);
    _update(reply, whole);
    return reply;
  }

  LiveText showThought(int index, String whole) {
    if (thoughtAt != index) finishThought();
    thoughtAt = index;
    final thought = this.thought ??= LiveText(whole);
    _update(thought, whole);
    return thought;
  }

  void finishReply([String? whole]) {
    reply?.finish(whole);
    reply = null;
  }

  void finishThought() {
    thought?.finish();
    thought = null;
    thoughtAt = null;
  }

  void dispose() {
    finishReply();
    finishThought();
  }

  static void _update(LiveText live, String whole) {
    if (whole.length == live.length && whole == live.text) return;
    if (whole.startsWith(live.text)) {
      live.add(whole.substring(live.length));
    } else {
      live.replace(whole);
    }
  }
}
