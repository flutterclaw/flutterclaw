import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:meta/meta.dart';

/// The state a provider wants back with an answer, and the shape of the answer.
///
/// The state refers to the pieces of the answer by their place, but a row keeps
/// all text in one column and all calls in another. The shape puts every piece
/// back where it was. With the pieces in another order the provider refuses the
/// answer, and with it every later request of the conversation.
@immutable
final class StoredReplay {
  const StoredReplay._(this.state, this._shape);

  /// Null when there is no state, or when a row with [text] and [calls] does
  /// not hold the whole [answer].
  static StoredReplay? of(
    LlmMessage answer, {
    required String text,
    List<ToolCallPart> calls = const [],
  }) {
    final state = answer.replay;
    if (state == null || answer.text != text) return null;
    final shape = <int>[];
    for (final part in answer.parts) {
      switch (part) {
        case TextPart(:final text):
          shape.add(text.length);
        case ToolCallPart():
          shape.add(_call);
        case MediaPart() || ToolResultPart():
          return null; // Files of an answer are not sent back.
      }
    }
    final replay = StoredReplay._(state, shape);
    return replay.piecesOf(text, calls) == null ? null : replay;
  }

  /// Reads what [encode] wrote.
  static StoredReplay? decode(String? text) {
    final json = text == null ? null : tryDecodeJsonObject(text);
    final shape = json?['shape'];
    if (json == null || shape is! List<Object?>) return null;
    return StoredReplay._(
      ReplayState(
        format: json.requireStr('format'),
        host: json.requireStr('host'),
        model: json.requireStr('model'),
        items: json.objects('items'),
      ),
      shape.whereType<int>().toList(),
    );
  }

  static const int _call = -1;

  final ReplayState state;

  /// The length of each piece of text, and [_call] for each call.
  final List<int> _shape;

  String encode() => jsonEncode({...state.toJson(), 'shape': _shape});

  /// The pieces of the answer in the order in which they came. Null when [text]
  /// and [calls] are no longer those of the answer.
  List<ContentPart>? piecesOf(String text, List<ToolCallPart> calls) {
    final pieces = <ContentPart>[];
    var start = 0;
    var call = 0;
    for (final length in _shape) {
      if (length == _call) {
        if (call == calls.length) return null;
        pieces.add(calls[call++]);
      } else {
        final end = start + length;
        if (end > text.length) return null;
        pieces.add(TextPart(text.substring(start, end)));
        start = end;
      }
    }
    return start == text.length && call == calls.length ? pieces : null;
  }
}
