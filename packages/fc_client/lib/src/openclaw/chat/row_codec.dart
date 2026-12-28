import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';

/// Writes a transcript entry in the shape the gateway sends, so that
/// [ChatMessage.fromJson] reads it again from what the phone remembers.
///
/// The bytes of pictures that came inline are left out.
JsonMap rowOf(ChatMessage message) => withoutNulls({
  'role': message.role.name,
  'content': [for (final part in message.parts) ?_partOf(part)],
  'timestamp': message.at?.millisecondsSinceEpoch,
  'idempotencyKey': message.idempotencyKey,
  'model': message.model,
  'provider': message.provider,
  'stopReason': message.stopReason,
  'toolCallId': message.toolCallId,
  'toolName': message.toolName,
  'isError': message.isError ? true : null,
  'errorMessage': message.errorMessage,
  'openclawRunError': switch (message.failure) {
    null => null,
    final failure => withoutNulls({
      'runId': message.runId,
      'summary': failure.message,
      'cause': withoutNulls({
        'failoverReason': failure.reason,
        'provider': failure.provider,
        'model': failure.model,
        'httpStatus': failure.httpStatus,
      }),
    }),
  },
  'openclawAbort': message.wasAborted ? {'aborted': true} : null,
  '__openclaw': withoutNulls({
    'id': message.id,
    'seq': message.seq,
    'runId': message.runId,
    'kind': message.kind,
    'media': message.media.isEmpty
        ? null
        : [for (final media in message.media) _mediaOf(media)],
  }),
});

JsonMap _mediaOf(ChatMedia media) => withoutNulls({
  'url': media.url,
  'contentType': media.contentType,
  'kind': media.kind,
  'fileName': media.fileName,
  'sizeBytes': media.sizeBytes,
  'width': media.width,
  'height': media.height,
  'durationMs': media.durationMs,
});

/// The longest text of a tool result that is remembered.
const _maxResult = 8000;

JsonMap? _partOf(ChatPart part) => switch (part) {
  TextPart(:final text) => {
    'type': 'text',
    'text': text.length > 100000 ? text.substring(0, 100000) : text,
  },
  ThinkingPart(:final text) => {'type': 'thinking', 'thinking': text},
  ToolCallPart(:final id, :final name, :final arguments) => {
    'type': 'toolCall',
    'id': id,
    'name': name,
    'arguments': _small(arguments),
  },
  ImagePart(:final url) =>
    url == null
        ? null
        : withoutNulls({
            'type': 'image',
            'url': url,
            'mimeType': part.mimeType,
            'fileName': part.name,
            'sizeBytes': part.sizeBytes,
            'width': part.width,
            'height': part.height,
          }),
  FilePart(:final media) => {
    'type': 'attachment',
    'attachment': _mediaOf(media),
  },
};

/// [value] without long texts, such as the content of a file that was written.
JsonMap _small(JsonMap value) => {
  for (final MapEntry(:key, value: entry) in value.entries)
    key: entry is String && entry.length > _maxResult
        ? entry.substring(0, _maxResult)
        : entry,
};
