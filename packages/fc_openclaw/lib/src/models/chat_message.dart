import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'run_event.dart';
import 'system.dart';

/// Who a transcript entry comes from.
enum ChatRole { user, assistant, toolResult, system }

/// A part of a message.
@immutable
sealed class ChatPart {
  const ChatPart();

  /// Decodes a content block; null for kinds this client does not know.
  static ChatPart? tryParse(JsonMap json) {
    switch (json['type']) {
      case 'text' || 'input_text' || 'output_text':
        return TextPart(json.str('text') ?? '');
      case 'thinking':
        return ThinkingPart(json.str('thinking') ?? json.str('text') ?? '');
      case 'toolCall' || 'tool_use' || 'toolUse':
        final id = json.text('id');
        final name = json.text('name');
        if (id == null || name == null) return null;
        return ToolCallPart(
          id: id,
          name: name,
          arguments:
              json.object('arguments') ?? json.object('input') ?? const {},
        );
      case 'image':
        final source = json.object('source');
        return ImagePart(
          data: json.text('data') ?? source?.text('data'),
          url: json.text('url') ?? source?.text('url'),
          mimeType: json.text('mimeType') ?? source?.text('media_type'),
          name: json.text('fileName') ?? json.text('alt'),
          sizeBytes: json.integer('sizeBytes'),
          width: json.integer('width'),
          height: json.integer('height'),
        );
      case 'input_image':
        // A picture that a reply carries along, always inline.
        final url = json.str('image_url');
        return url == null ? null : _inlineImage(url);
      case 'attachment':
        final media = switch (json.object('attachment')) {
          final attachment? => ChatMedia.tryParse(attachment),
          null => null,
        };
        return media == null ? null : FilePart(media);
      case 'audio' || 'video':
        final media = ChatMedia.tryParse({'kind': json['type'], ...json});
        return media == null ? null : FilePart(media);
      default:
        return null;
    }
  }

  static ImagePart? _inlineImage(String url) {
    final comma = url.indexOf(',');
    final header = RegExp(
      r'^data:(image/[a-z0-9.+-]+);base64$',
      caseSensitive: false,
    ).firstMatch(comma < 0 ? '' : url.substring(0, comma));
    return header == null
        ? null
        : ImagePart(
            data: url.substring(comma + 1),
            mimeType: header[1]!.toLowerCase(),
          );
  }
}

final class TextPart extends ChatPart {
  const TextPart(this.text);

  final String text;
}

final class ThinkingPart extends ChatPart {
  const ThinkingPart(this.text);

  final String text;
}

final class ToolCallPart extends ChatPart {
  const ToolCallPart({
    required this.id,
    required this.name,
    required this.arguments,
  });

  final String id;
  final String name;
  final JsonMap arguments;
}

final class ImagePart extends ChatPart {
  const ImagePart({
    this.data,
    this.url,
    this.mimeType,
    this.name,
    this.sizeBytes,
    this.width,
    this.height,
  });

  /// Base64.
  final String? data;
  final String? url;
  final String? mimeType;

  /// The name of its file, or what it shows in some words.
  final String? name;
  final int? sizeBytes;
  final int? width;
  final int? height;
}

/// A document, a sound or a video that an agent sends.
final class FilePart extends ChatPart {
  const FilePart(this.media);

  final ChatMedia media;
}

/// A file of a message. The gateway keeps the bytes.
///
/// The gateway uses other names for what users attach than for what agents send.
@immutable
final class ChatMedia {
  const ChatMedia({
    required this.url,
    this.contentType,
    this.kind,
    this.fileName,
    this.sizeBytes,
    this.width,
    this.height,
    this.durationMs,
  });

  static ChatMedia? tryParse(JsonMap json) {
    final url = json.text('url');
    if (url == null) return null;
    return ChatMedia(
      url: url,
      contentType: json.text('contentType') ?? json.text('mimeType'),
      kind: json.text('kind'),
      fileName: json.text('fileName') ?? json.text('label'),
      sizeBytes: json.integer('sizeBytes'),
      width: json.integer('width'),
      height: json.integer('height'),
      durationMs: json.integer('durationMs'),
    );
  }

  /// `media://...` or a path below its address, which only the gateway
  /// understands.
  final String url;
  final String? contentType;

  /// `image`, `audio`, `video` or `document`.
  final String? kind;
  final String? fileName;
  final int? sizeBytes;
  final int? width;
  final int? height;
  final int? durationMs;
}

/// One entry of a transcript.
@immutable
final class ChatMessage {
  const ChatMessage({
    required this.role,
    this.id,
    this.seq,
    this.runId,
    this.parts = const [],
    this.at,
    this.idempotencyKey,
    this.model,
    this.provider,
    this.stopReason,
    this.toolCallId,
    this.toolName,
    this.isError = false,
    this.errorMessage,
    this.failure,
    this.wasAborted = false,
    this.kind,
    this.media = const [],
  });

  factory ChatMessage.fromJson(JsonMap json) {
    final meta = json.object('__openclaw') ?? const {};
    final content = json['content'];
    final runError = json.object('openclawRunError');
    return ChatMessage(
      role: switch (json.str('role')) {
        'user' => ChatRole.user,
        'assistant' => ChatRole.assistant,
        'toolResult' || 'tool' => ChatRole.toolResult,
        _ => ChatRole.system,
      },
      id: meta.text('id'),
      seq: meta.integer('seq'),
      runId: meta.text('runId') ?? runError?.text('runId'),
      parts: switch (content) {
        final String text => [TextPart(text)],
        _ => [
          for (final block in json.objects('content'))
            ?ChatPart.tryParse(block),
        ],
      },
      at: readMs(json, 'timestamp'),
      idempotencyKey:
          json.text('idempotencyKey') ?? meta.text('idempotencyKey'),
      model: json.text('model'),
      provider: json.text('provider'),
      stopReason: json.text('stopReason'),
      toolCallId: json.text('toolCallId'),
      toolName: json.text('toolName'),
      isError: json.flag('isError'),
      errorMessage: json.text('errorMessage'),
      failure: RunFailure.tryParseNotice(runError),
      wasAborted:
          (json.object('openclawAbort')?.flag('aborted') ?? false) ||
          _aborted.contains(json.str('stopReason')?.toLowerCase()),
      kind: meta.text('kind'),
      media: [
        for (final item in meta.objects('media')) ?ChatMedia.tryParse(item),
      ],
    );
  }

  static const _aborted = {
    'aborted',
    'cancelled',
    'canceled',
    'timeout',
    'timed_out',
  };

  final ChatRole role;

  /// Stable id of the transcript entry; null in live previews.
  final String? id;

  /// Position in the transcript.
  final int? seq;
  final String? runId;
  final List<ChatPart> parts;
  final DateTime? at;

  /// `<key>:user` for the message sent with idempotency key `<key>`.
  final String? idempotencyKey;
  final String? model;
  final String? provider;
  final String? stopReason;
  final String? toolCallId;
  final String? toolName;

  /// Whether a tool failed.
  final bool isError;

  /// What the provider said about a failed answer. Newer gateways put words for
  /// people into the text instead.
  final String? errorMessage;

  /// Set on the system entry about a run that ended without an answer.
  final RunFailure? failure;

  /// Whether somebody or a time limit stopped the agent here.
  final bool wasAborted;

  /// Marks system entries, such as `reset`.
  final String? kind;
  final List<ChatMedia> media;

  /// All text parts together.
  String get text => [
    for (final p in parts)
      if (p is TextPart) p.text,
  ].join();

  Iterable<ToolCallPart> get toolCalls => parts.whereType();

  /// Whether this is the user message sent with [idempotencyKey].
  bool isSentWith(String key) =>
      role == ChatRole.user &&
      (idempotencyKey == key || idempotencyKey == '$key:user');
}

/// A page of a transcript, oldest entry first.
@immutable
final class ChatHistory {
  const ChatHistory({
    required this.messages,
    this.sessionId,
    this.nextOffset,
    this.total,
    this.inFlight,
    this.thinkingLevel,
  });

  factory ChatHistory.fromJson(JsonMap json) => ChatHistory(
    sessionId: json.text('sessionId'),
    messages: [
      for (final item in json.objects('messages'))
        // Incremental answers wrap each entry.
        ChatMessage.fromJson(item.object('message') ?? item),
    ],
    nextOffset: json.flag('hasMore') ? json.integer('nextOffset') : null,
    total: json.integer('totalMessages'),
    inFlight: InFlightRun.tryParse(json.object('inFlightRun')),
    thinkingLevel: json.text('thinkingLevel'),
  );

  final String? sessionId;
  final List<ChatMessage> messages;

  /// Where older entries start, or null if there are none.
  final int? nextOffset;
  final int? total;

  /// The run that is writing right now.
  final InFlightRun? inFlight;
  final String? thinkingLevel;
}

/// What a run has produced so far, for a client that joins in the middle.
@immutable
final class InFlightRun {
  const InFlightRun({
    required this.runId,
    this.text = '',
    this.startedAt,
    this.events = const [],
  });

  static InFlightRun? tryParse(JsonMap? json) {
    final runId = json?.text('runId');
    if (json == null || runId == null) return null;
    return InFlightRun(
      runId: runId,
      text: json.str('text') ?? '',
      startedAt: readMs(json, 'startedAt'),
      events: [
        for (final event in json.objects('events'))
          ?AgentEvent.tryParse({'runId': runId, ...event}),
      ],
    );
  }

  final String runId;
  final String text;
  final DateTime? startedAt;

  /// Tool calls, stages and pending approvals so far.
  final List<AgentEvent> events;
}

/// A file to send along with a message.
@immutable
final class ChatAttachment {
  const ChatAttachment({
    required this.base64,
    required this.mimeType,
    this.fileName,
  });

  final String base64;
  final String mimeType;
  final String? fileName;

  JsonMap toJson() => {
    'type': mimeType.startsWith('image/') ? 'image' : 'file',
    'mimeType': mimeType,
    'fileName': ?fileName,
    'content': base64,
  };
}
