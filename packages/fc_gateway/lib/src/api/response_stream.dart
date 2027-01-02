import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'answer_files.dart';
import 'api_turn.dart';
import 'delta_joiner.dart';
import 'path_scrubber.dart';
import 'response_items.dart';
import 'sse_body.dart';
import 'turn_frames.dart';
import 'turn_result.dart';

/// A turn as the events of a streamed response.
final class ResponseStream {
  ResponseStream(
    this._body, {
    required this.id,
    required this.createdAt,
    required this.model,
    required this._runtime,
    required this._room,
  }) : _scrub = PathScrubber(_runtime) {
    _text = DeltaJoiner(
      _delta,
      window: _runtime.energy.state.limits.textInterval,
      paths: _scrub.stream(),
    );
  }

  final SseBody _body;
  final String id;
  final int createdAt;
  final ModelLabel model;
  final ClawRuntime _runtime;

  /// For pictures, see [roomForPictures].
  final int _room;
  final PathScrubber _scrub;
  late final DeltaJoiner _text;
  final StringBuffer _said = StringBuffer();
  final List<JsonMap> _tools = [];
  final String _messageId = _itemId('msg');
  int? _messageIndex;
  int _items = 0;
  int _sequence = 0;

  /// Follows [turn] and completes with the finished envelope as it is kept,
  /// where pictures have only their names.
  Future<(JsonMap, TurnResult)> follow(ApiTurn turn) async {
    _send('response.created', {
      'response': responseBody(
        id: id,
        status: 'in_progress',
        createdAt: createdAt,
        model: model.planned,
        output: const [],
      ),
    });
    turn.listen(_on);
    final result = await turn.result;
    final files = await showFiles(_runtime, result.media, room: _room);
    return (_end(result, files), result);
  }

  void _on(RuntimeEvent event) {
    switch (event) {
      case TextStreamed():
        _text.add(event.text, segment: event.segment);
      case SegmentSealed():
        _text.seal();
      case ToolStarted():
        _toolItem(
          'fc',
          functionCall(
            name: event.toolName,
            arguments: jsonEncode(_scrub.json(event.arguments)),
            callId: event.callId,
          ),
        );
      case ToolCompleted():
        _toolItem('fco', {
          'type': 'function_call_output',
          'call_id': event.callId,
          'output': [
            {'type': 'input_text', 'text': _scrub.text(event.result.text)},
          ],
        });
      default:
    }
  }

  void _delta(String delta) {
    _openMessage();
    _said.write(delta);
    _send('response.output_text.delta', {
      'item_id': _messageId,
      'output_index': _messageIndex,
      'content_index': 0,
      'delta': delta,
      'logprobs': const <Object?>[],
    });
  }

  void _openMessage() {
    if (_messageIndex != null) return;
    _messageIndex = _items++;
    _send('response.output_item.added', {
      'output_index': _messageIndex,
      'item': {
        'id': _messageId,
        'type': 'message',
        'status': 'in_progress',
        'role': 'assistant',
        'content': const <Object?>[],
      },
    });
  }

  void _toolItem(String kind, JsonMap item) {
    _text.seal();
    _tools.add(item);
    final index = _items++;
    final itemId = _itemId(kind);
    JsonMap withStatus(String status) => {
      'id': itemId,
      'type': item['type'],
      'status': status,
      for (final entry in item.entries)
        if (entry.key != 'type') entry.key: entry.value,
    };
    // A result is complete when it arrives; a call is announced first.
    _send('response.output_item.added', {
      'output_index': index,
      'item': withStatus(kind == 'fc' ? 'in_progress' : 'completed'),
    });
    _send('response.output_item.done', {
      'output_index': index,
      'item': withStatus('completed'),
    });
  }

  JsonMap _end(TurnResult result, String files) {
    _text.seal();
    if (_said.isEmpty && result.text.isNotEmpty) {
      _delta(_scrub.text(result.text));
    }
    final words = '$_said';
    if (files.isNotEmpty) _delta(_said.isEmpty ? files : '\n\n$files');
    _openMessage();
    final said = '$_said';
    _send('response.output_text.done', {
      'item_id': _messageId,
      'output_index': _messageIndex,
      'content_index': 0,
      'text': said,
      'logprobs': const <Object?>[],
    });
    _send('response.output_item.done', {
      'output_index': _messageIndex,
      'item': {
        'id': _messageId,
        'type': 'message',
        'status': 'completed',
        'role': 'assistant',
        'content': [
          {'type': 'output_text', 'text': said},
        ],
      },
    });
    JsonMap envelope(String text) => responseBody(
      id: id,
      status: responseStatus(result),
      createdAt: createdAt,
      model: model.after(result),
      output: [..._tools, messageItem(text)],
      result: result,
    );
    _send(
      result.outcome == TurnOutcome.failed
          ? 'response.failed'
          : 'response.completed',
      {'response': envelope(said)},
    );
    _text.dispose();
    _body.close();
    return envelope(withFiles(words, fileLines(_runtime, result.media)));
  }

  void _send(String type, JsonMap fields) => _body.add(
    encodeSse(
      jsonEncode({'type': type, ...fields, 'sequence_number': _sequence++}),
      event: type,
    ),
  );

  static String _itemId(String kind) => '${kind}_${newUuidHex().substring(8)}';
}
