import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'answer_files.dart';
import 'api_call.dart';
import 'api_turn.dart';
import 'delta_joiner.dart';
import 'path_scrubber.dart';
import 'run_book.dart';
import 'run_log.dart';
import 'turn_frames.dart';
import 'turn_result.dart';

/// Writes what happens in the turn of [run] into its log, in the events of
/// `/v1/runs/{id}/events`.
final class RunFeed {
  RunFeed(
    this._run,
    this._log, {
    required this._runtime,
    required this._room,
    required this._clock,
    required this._canApprove,
  }) : _scrub = PathScrubber(_runtime) {
    _text = DeltaJoiner(
      (delta) => _add('message.delta', {'delta': delta}),
      window: _runtime.energy.state.limits.textInterval,
      paths: _scrub.stream(),
    );
  }

  static const int _previewChars = 500;

  final Run _run;
  final ClawRuntime _runtime;

  /// For pictures, see [roomForPictures].
  final int _room;
  final RunLog _log;
  final Clock _clock;
  final bool _canApprove;
  final PathScrubber _scrub;
  late final DeltaJoiner _text;
  final StringBuffer _reasoning = StringBuffer();

  /// Follows [turn] to its end.
  void follow(ApiTurn turn) {
    turn.listen(_on);
    turn.result.then(
      (result) async =>
          _end(result, await showFiles(_runtime, result.media, room: _room)),
    );
  }

  void _on(RuntimeEvent event) {
    switch (event) {
      case TextStreamed():
        _text.add(event.text, segment: event.segment);
      case ReasoningStreamed():
        _reasoning.write(event.text);
      case SegmentSealed():
        _text.seal();
        if (event.text.trim().isEmpty) return;
        _flushReasoning();
        _add('message.interim', {
          'text': _scrub.text(event.text.trim()),
          'already_streamed': true,
        });
      case ToolStarted():
        _text.seal();
        _add('tool.started', {
          'tool': event.toolName,
          'preview': _scrub.text(event.summary),
          'tool_call_id': event.callId,
        });
      case ToolCompleted():
        _add('tool.completed', {
          'tool': event.toolName,
          'duration': event.duration.inMilliseconds / 1000,
          'error': event.result.isError,
          'tool_call_id': event.callId,
          'preview': _cut(_scrub.text(event.result.text)),
        });
      case PromptOpened(:final prompt) when _canApprove:
        _run.promptIds.add(prompt.id);
        switch (prompt) {
          case ApprovalPrompt():
            _add('approval.request', {
              ...pendingApproval(prompt, scrub: _scrub),
            });
          case ClarifyPrompt():
            _add('clarify.request', {...pendingClarify(prompt, scrub: _scrub)});
        }
      case PromptSettled(:final prompt) when _canApprove:
        _add(
          prompt is ApprovalPrompt ? 'approval.settled' : 'clarify.settled',
          {'prompt_id': prompt.id, 'execution_generation': prompt.generation},
        );
      default:
    }
  }

  /// [files] is what the answer says about its files.
  void _end(TurnResult result, String files) {
    _text.seal();
    final flags = outcomeFlags(result);
    _flushReasoning();
    switch (result.outcome) {
      case TurnOutcome.completed:
        _add('run.completed', {
          ...flags,
          'output': replyText(result, _scrub, files: files),
          'usage': usageBlock(result.usage),
          'runtime': runtimeBlock(result.model),
        });
      case TurnOutcome.failed:
        _add('run.failed', {'error': turnErrorText(result), ...flags});
      case TurnOutcome.interrupted || TurnOutcome.cancelled:
        _add('run.cancelled', {
          ...flags,
          'turn_exit_reason': _run.isStopRequested
              ? 'interrupted_by_user'
              : 'interrupted',
        });
    }
    _run.updatedAt = _clock.now();
    _text.dispose();
    _log.finish();
  }

  void _flushReasoning() {
    if (_reasoning.isEmpty) return;
    final text = _reasoning.toString();
    _reasoning.clear();
    _add('reasoning.available', {'text': _scrub.text(text)});
  }

  void _add(String name, JsonMap fields) {
    // Text that waits belongs before whatever comes now.
    if (name != 'message.delta') _text.flush();
    _run.lastEvent = name;
    _run.updatedAt = _clock.now();
    _log.add({
      'event': name,
      'run_id': _run.runId,
      'timestamp': unixSeconds(_run.updatedAt),
      ...fields,
    });
  }

  static String _cut(String text) => text.length <= _previewChars
      ? text
      : String.fromCharCodes(text.runes.take(_previewChars));
}
