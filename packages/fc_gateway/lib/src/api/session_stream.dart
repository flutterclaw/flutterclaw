import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../path_stream.dart';

import 'answer_files.dart';
import 'api_call.dart';
import 'api_turn.dart';
import 'delta_joiner.dart';
import 'path_scrubber.dart';
import 'run_book.dart';
import 'session_rows.dart';
import 'sse_body.dart';
import 'turn_frames.dart';
import 'turn_result.dart';

/// The events of `/api/sessions/{id}/chat/stream`.
final class SessionStream {
  SessionStream(
    this._body,
    this._run, {
    required this._runtime,
    required this._room,
    required this._clock,
    required this._sessionId,
    required this._canApprove,
  }) : _scrub = PathScrubber(_runtime),
       _messageId = 'msg_${newUuidHex()}' {
    _text = DeltaJoiner(
      (delta) =>
          _send('assistant.delta', {'message_id': _messageId, 'delta': delta}),
      window: _runtime.energy.state.limits.textInterval,
      paths: _scrub.stream(),
    );
    _thought = _scrub.stream();
  }

  final SseBody _body;
  final Run _run;
  final ClawRuntime _runtime;

  /// For pictures, see [roomForPictures].
  final int _room;
  final Clock _clock;
  final String _sessionId;
  final bool _canApprove;
  final PathScrubber _scrub;
  final String _messageId;
  late final DeltaJoiner _text;
  late final PathStream _thought;
  int _seq = 0;

  /// Sends the opening events and follows [turn] to its end.
  void follow(ApiTurn turn, {required String asked, ModelRef? model}) {
    _send('run.started', {
      'user_message': {'role': 'user', 'content': asked},
      'runtime': runtimeBlock(model),
    });
    _send('message.started', {
      'message': {'id': _messageId, 'role': 'assistant'},
    });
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
        if (event.text.trim().isEmpty) return;
        _send('assistant.commentary', {
          'message_id': _messageId,
          'text': _scrub.text(event.text.trim()),
          'already_streamed': true,
        });
      case ToolStarted():
        _seal();
        _send('tool.started', {
          'message_id': _messageId,
          'tool_name': event.toolName,
          'preview': _scrub.text(event.summary),
          'args': _scrub.json(event.arguments),
          'tool_call_id': event.callId,
        });
      case ToolCompleted():
        _send(event.result.isError ? 'tool.failed' : 'tool.completed', {
          'message_id': _messageId,
          'tool_name': event.toolName,
          'preview': null,
          'args': null,
          'tool_call_id': event.callId,
        });
      case PromptOpened(prompt: final ApprovalPrompt prompt) when _canApprove:
        _run.promptIds.add(prompt.id);
        _send('approval.request', {
          ...pendingApproval(prompt, scrub: _scrub),
          'message_id': _messageId,
        });
      default:
    }
  }

  void _think(String delta) {
    if (delta.isEmpty) return;
    _send('tool.progress', {
      'message_id': _messageId,
      'tool_name': '_thinking',
      'delta': delta,
    });
  }

  /// Nothing more belongs to the text and the reasoning so far.
  void _seal() {
    _think(_thought.close());
    _text.seal();
  }

  /// [files] is what the answer says about its files.
  void _end(TurnResult result, String files) {
    _seal();
    if (files.isNotEmpty) {
      _send('assistant.delta', {
        'message_id': _messageId,
        'delta': _text.hasText ? '\n\n$files' : files,
      });
    }
    final flags = outcomeFlags(result);
    final model = runtimeBlock(result.model);
    if (result.outcome == TurnOutcome.failed) {
      _send('error', {'message': turnErrorText(result)});
    } else {
      _send('assistant.completed', {
        'message_id': _messageId,
        'content': replyText(result, _scrub, files: files),
        ...flags,
        'runtime': model,
      });
      final admission = _runtime.prompts.find(_run.admissionId);
      _send(
        result.outcome == TurnOutcome.completed
            ? 'run.completed'
            : 'run.cancelled',
        {
          'message_id': _messageId,
          ...flags,
          'messages': admission == null
              ? const <Object?>[]
              : [
                  for (final message in turnMessages(_runtime, admission))
                    if (message.displayKind != 'hidden')
                      messageRow(message, _scrub),
                ],
          'usage': usageBlock(result.usage),
          'runtime': model,
        },
      );
    }
    _send('done', {});
    _run.updatedAt = _clock.now();
    _text.dispose();
    _body.close();
  }

  void _send(String name, JsonMap fields) {
    if (name != 'assistant.delta') _text.flush();
    _run.lastEvent = name;
    _body.add(
      encodeSse(
        jsonEncode({
          ...fields,
          'session_id': _sessionId,
          'run_id': _run.runId,
          'seq': ++_seq,
          'ts': unixSeconds(_clock.now()),
        }),
        event: name,
      ),
    );
  }
}
