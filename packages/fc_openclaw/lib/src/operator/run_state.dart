import 'package:fc_core/fc_core.dart';

import '../models/chat_message.dart';
import '../models/run_event.dart';

/// One tool call of a run, updated as it proceeds.
final class ToolState {
  ToolState(this.callId, this.name);

  final String callId;
  String name;
  JsonMap arguments = const {};

  /// The output so far, or all of it once the call has ended.
  String output = '';
  bool isRunning = true;
  bool isError = false;
}

/// What a run has produced so far.
///
/// It is updated in place, because copying the text for every token would cost
/// a phone more than showing it. Read it when an update says so; do not keep
/// parts of it.
final class RunState {
  RunState(this.runId);

  final String runId;
  final StringBuffer _text = StringBuffer();
  final Map<String, StringBuffer> _thinking = {};
  final Map<String, ToolState> _tools = {};
  bool _startsOver = false;

  /// The connection that last delivered something of this run.
  int lastEpoch = 0;

  /// The connection that last delivered text, which makes the local text at
  /// least as new as any answer to a question on that connection.
  int _textEpoch = 0;

  /// The last stage reported, such as `preparing_context` or `retrying`.
  String phase = '';

  /// The gateway's words for [phase], if it has any.
  String? phaseMessage;

  /// When the gateway asks the provider again after a failure.
  DateTime? retryAt;

  /// Set while the run waits for this approval.
  String? waitingForApprovalId;

  /// Null while the run goes on.
  RunOutcome? outcome;

  /// The answer so far.
  String get text => _text.toString();

  bool get hasText => _text.isNotEmpty;

  /// The model's reasoning so far, one entry per stretch.
  List<String> get thinking => [for (final t in _thinking.values) '$t'];

  /// Tool calls in the order in which they started.
  Iterable<ToolState> get tools => _tools.values;

  bool get isOver => outcome != null;

  /// Moves on to stage [next]. What the gateway said about the one before no
  /// longer holds.
  void enter(String next, {String? message, DateTime? retryAt}) {
    final isSame = phase == next;
    phase = next;
    phaseMessage = message ?? (isSame ? phaseMessage : null);
    this.retryAt = retryAt ?? (isSame ? this.retryAt : null);
  }

  /// Takes over what the gateway says the run has written, unless [epoch] has
  /// already delivered newer text.
  void startFrom(InFlightRun snapshot, int epoch) {
    lastEpoch = epoch;
    // An approval still pending is among the events of the snapshot; one that
    // was answered meanwhile is not mentioned.
    waitingForApprovalId = null;
    if (_textEpoch == epoch) return;
    _text
      ..clear()
      ..write(snapshot.text);
  }

  /// Returns the text to append, or null if the whole text changed.
  String? addDelta(ChatDelta event) {
    enter('answering');
    // Shortly before the end the gateway clears the text and then sends the
    // final message. Clearing the screen too would make the answer blink, so
    // the old text stays until something replaces it.
    if (event.replaces && event.delta.isEmpty) {
      _startsOver = true;
      return '';
    }
    final full = event.fullText;
    if (full != null || event.replaces || _startsOver) {
      final before = _startsOver ? null : text;
      final after = full ?? event.delta;
      _startsOver = false;
      _textEpoch = lastEpoch;
      _text
        ..clear()
        ..write(after);
      final extends_ = before != null && after.startsWith(before);
      return extends_ ? after.substring(before.length) : null;
    }
    _textEpoch = lastEpoch;
    _text.write(event.delta);
    return event.delta;
  }

  /// Returns what to append to the stretch, or null if it changed as a whole.
  String? addThinking(AgentThinking event) {
    final buffer = _thinking.putIfAbsent(event.itemId, StringBuffer.new);
    final full = event.fullText;
    // The gateway sends all text of the stretch along with the new part, which
    // repairs whatever this client missed.
    if (full == null || full.length == buffer.length + event.delta.length) {
      buffer.write(event.delta);
      return event.delta;
    }
    final before = '$buffer';
    buffer
      ..clear()
      ..write(full);
    final extends_ = before.isNotEmpty && full.startsWith(before);
    return extends_ ? full.substring(before.length) : null;
  }

  ToolState addTool(AgentTool event) {
    final tool = _tools.putIfAbsent(
      event.callId,
      () => ToolState(event.callId, event.name),
    );
    if (event.name.isNotEmpty) tool.name = event.name;
    tool.arguments = event.arguments ?? tool.arguments;
    tool.output = event.output ?? tool.output;
    if (event.phase == ToolPhase.finished) {
      tool
        ..isRunning = false
        ..isError = event.isError;
    }
    return tool;
  }

  void end(RunOutcome result) {
    outcome = result;
    waitingForApprovalId = null;
    retryAt = null;
    for (final tool in _tools.values) {
      tool.isRunning = false;
    }
    final last = switch (result) {
      RunCompleted(:final message) ||
      RunAborted(:final message) => message?.text,
      _ => null,
    };
    if (last != null && last.isNotEmpty) {
      _text
        ..clear()
        ..write(last);
    }
  }
}

/// How a run ended.
sealed class RunOutcome {
  const RunOutcome();
}

final class RunCompleted extends RunOutcome {
  const RunCompleted({this.message, this.stopReason});

  /// Null if the run ended without words.
  final ChatMessage? message;
  final String? stopReason;
}

/// Somebody stopped the run.
final class RunAborted extends RunOutcome {
  const RunAborted({this.message});

  /// What had been written until then.
  final ChatMessage? message;
}

final class RunFailed extends RunOutcome {
  const RunFailed(this.failure);

  final RunFailure failure;
}

/// The run ended while this client was not connected. The transcript has what
/// came of it.
final class RunSettledUnseen extends RunOutcome {
  const RunSettledUnseen();
}
