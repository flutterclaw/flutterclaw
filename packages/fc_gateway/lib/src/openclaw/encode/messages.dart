import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// Takes the directories of this phone out of a text that leaves it.
typedef Scrub = String Function(String text);

/// [value], a JSON value, with every string in it cleaned by [scrub].
Object? scrubJson(Object? value, Scrub scrub) => switch (value) {
  final String text => scrub(text),
  final Map<Object?, Object?> map => {
    for (final MapEntry(:key, :value) in map.entries)
      '$key': scrubJson(value, scrub),
  },
  final List<Object?> list => [for (final item in list) scrubJson(item, scrub)],
  _ => value,
};

/// How much of a message a client wants, in characters.
final class TextLimits {
  const TextLimits({this.text = 100000, this.toolResult = 20000});

  final int text;
  final int toolResult;
}

/// Whether people are meant to see [message].
bool isShown(MessageRecord message) => message.displayKind != 'hidden';

/// A message of the assistant as `chat` events carry it.
JsonMap assistantMessage(String text, {required DateTime at}) => {
  'role': 'assistant',
  'content': [
    {'type': 'text', 'text': text},
  ],
  'timestamp': at.millisecondsSinceEpoch,
};

/// Whether the messages after [message] belong to the run it asked for. A note
/// sent while a run goes on does not begin another one.
bool startsRun(MessageRecord message) =>
    message.role == 'user' && message.displayKind != 'steer';

/// A stored message as clients see it.
///
/// [seq] is its position in the conversation, counted from 1 with those that
/// are not shown, so that it is the same on every page.
JsonMap transcriptRow(
  MessageRecord message, {
  required int? seq,
  required String? runId,
  required Scrub scrub,
  TextLimits limits = const TextLimits(),
}) {
  final isMark = message.displayKind == 'compaction';
  final key = startsRun(message) && message.submissionId != null
      ? '${message.submissionId}:user'
      : null;
  final isTool = message.role == 'tool';
  final text = clipText(
    // Of a tool, the shorter text is only a caption.
    scrub(isTool ? message.text : message.displayText ?? message.text),
    isTool ? limits.toolResult : limits.text,
  );
  return {
    ...switch (message.role) {
      'tool' => {
        'role': 'toolResult',
        'toolCallId': message.toolCallId ?? '',
        'toolName': message.toolName ?? 'tool',
        'content': _text(text),
        'isError': message.isError,
      },
      'assistant' when !isMark => _assistant(message, text, scrub, limits),
      'user' when !isMark => {
        'role': 'user',
        // Plain text here and parts elsewhere, as the reference stores them.
        'content': text,
        'idempotencyKey': ?key,
      },
      _ => {'role': 'system', 'content': _text(text)},
    },
    'timestamp': message.at.millisecondsSinceEpoch,
    '__openclaw': {
      'id': '${message.id}',
      'seq': ?seq,
      'runId': ?(message.role == 'user' ? null : runId),
      'idempotencyKey': ?key,
      if (isMark) 'kind': 'compaction',
      if (message.media.isNotEmpty)
        'media': [for (final part in message.media) mediaRow(part)],
    },
  };
}

JsonMap _assistant(
  MessageRecord message,
  String text,
  Scrub scrub,
  TextLimits limits,
) {
  final failed = message.displayKind == 'failed_turn';
  return {
    'role': 'assistant',
    'content': [
      if (message.reasoning case final reasoning? when reasoning.isNotEmpty)
        {
          'type': 'thinking',
          'thinking': clipText(scrub(reasoning), limits.text),
        },
      if (text.isNotEmpty) {'type': 'text', 'text': text},
      for (final call in message.toolCalls)
        {
          'type': 'toolCall',
          'id': call.id,
          'name': call.name,
          'arguments':
              // Paths look the same in the encoded text.
              tryDecodeJsonObject(scrub(call.argumentsJson)) ??
              const <String, Object?>{},
        },
    ],
    'stopReason': failed
        ? 'error'
        : message.toolCalls.isNotEmpty
        ? 'toolUse'
        : switch (message.finish) {
            'interrupted' => 'aborted',
            'length' => 'length',
            _ => 'stop',
          },
    'usage': ?_usage(message.usage),
  };
}

JsonMap? _usage(LlmUsage? usage) => usage == null
    ? null
    : {
        'input': usage.input,
        'output': usage.output,
        'cacheRead': usage.cacheRead,
        'cacheWrite': usage.cacheWrite,
        'totalTokens': usage.total,
      };

/// The name of a file of a message, which says nothing about this phone.
String mediaUrl(MediaPart part) => 'media://inbound/${part.blob.sha256}';

/// A file of a message, without its bytes.
JsonMap mediaRow(MediaPart part) => {
  'url': mediaUrl(part),
  'contentType': part.mimeType,
  'kind': switch (part.mimeType.split('/').first) {
    final kind && ('image' || 'audio' || 'video') => kind,
    _ => 'document',
  },
  'fileName': ?part.name,
  if (part.blob.bytes > 0) 'sizeBytes': part.blob.bytes,
};

List<JsonMap> _text(String text) => [
  {'type': 'text', 'text': text},
];

/// The first [max] characters of [text], with a mark if there were more.
String clipText(String text, int max) {
  if (text.length <= max) return text;
  // Not between the halves of a character outside the basic plane.
  final isSplit = text.codeUnitAt(max - 1) & 0xFC00 == 0xD800;
  return '${text.substring(0, isSplit ? max - 1 : max)}\n...(truncated)...';
}
