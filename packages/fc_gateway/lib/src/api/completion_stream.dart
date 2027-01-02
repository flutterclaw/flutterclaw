import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../path_stream.dart';

import 'answer_files.dart';
import 'api_turn.dart';
import 'completion_frames.dart';
import 'delta_joiner.dart';
import 'path_scrubber.dart';
import 'run_book.dart';
import 'sse_body.dart';
import 'turn_frames.dart';
import 'turn_result.dart';

/// A turn as the chunks of a streamed chat completion.
final class CompletionStream {
  CompletionStream(
    this._body,
    this._frames,
    this._run, {
    required this._runtime,
    required this._room,
    required this._clock,
    required this._canApprove,
  }) : _scrub = PathScrubber(_runtime) {
    _text = DeltaJoiner(
      (delta) => _body.add(_frames.content(delta)),
      window: _runtime.energy.state.limits.textInterval,
      paths: _scrub.stream(),
    );
    _thought = _scrub.stream();
  }

  final SseBody _body;
  final CompletionFrames _frames;
  final Run _run;
  final ClawRuntime _runtime;

  /// For pictures, see [roomForPictures].
  final int _room;
  final Clock _clock;
  final bool _canApprove;
  final PathScrubber _scrub;
  late final DeltaJoiner _text;
  late final PathStream _thought;

  void follow(ApiTurn turn) {
    _body.add(_frames.role());
    turn.listen(_on);
    turn.result.then(
      (result) async =>
          _end(result, await showFiles(_runtime, result.media, room: _room)),
    );
  }

  void _on(RuntimeEvent event) {
    switch (event) {
      case TextStreamed():
        _think(_thought.close());
        _text.add(event.text, segment: event.segment);
      case ReasoningStreamed():
        _think(_thought.add(event.text));
      case SegmentSealed():
        _seal();
      case ToolStarted():
        _seal();
        _send(
          _frames.toolStarted(
            event.toolName,
            event.callId,
            _scrub.text(event.summary),
          ),
        );
      case ToolCompleted():
        _send(_frames.toolCompleted(event.toolName, event.callId));
      case TurnStatusChanged() when event.text.isNotEmpty:
        _send(_frames.status(event.kind, _scrub.text(event.text)));
      case PromptOpened(prompt: final ApprovalPrompt prompt) when _canApprove:
        _run.promptIds.add(prompt.id);
        _send(
          _frames.approval(
            approvalRequest(
              prompt,
              runId: _run.runId,
              now: _clock.now(),
              scrub: _scrub,
            ),
          ),
        );
      default:
    }
  }

  void _think(String delta) {
    if (delta.isNotEmpty) _send(_frames.reasoning(delta));
  }

  /// Nothing more belongs to the text and the reasoning so far.
  void _seal() {
    _think(_thought.close());
    _text.seal();
  }

  /// [files] is what the answer says about its files.
  void _end(TurnResult result, String files) {
    _seal();
    // An answer that never streamed still has to reach the client.
    if (!_text.hasText && result.text.isNotEmpty) {
      _text.add(_scrub.text(result.text), segment: 0);
    }
    _text.seal();
    if (files.isNotEmpty) {
      _body.add(_frames.content(_text.hasText ? '\n\n$files' : files));
    }
    _body.add(_frames.finish(result));
    _run.updatedAt = _clock.now();
    _text.dispose();
    _body.close(CompletionFrames.done);
  }

  void _send(String frame) {
    _text.flush();
    _body.add(frame);
  }
}
