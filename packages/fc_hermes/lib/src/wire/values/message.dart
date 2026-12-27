import 'package:fc_core/fc_core.dart';

import '../json_fields.dart';

/// One row of a transcript.
///
/// The same row has three shapes on the wire: the model view (`content`), the
/// display projection (`text`) and the REST row (`id` instead of `row_id`).
final class HermesMessage {
  const HermesMessage({
    required this.role,
    required this.text,
    this.content,
    this.rowId,
    this.messageUid,
    this.timestamp,
    this.reasoning,
    this.toolCallId,
    this.toolName,
    this.toolArguments,
    this.toolContext,
    this.toolCalls = const [],
    this.finishReason,
    this.submissionId,
    this.displayKind,
    this.raw = const {},
  });

  factory HermesMessage.fromJson(JsonMap json) {
    final content = json['content'];
    final metadata = json.object('display_metadata');
    return HermesMessage(
      role: json.str('role') ?? 'assistant',
      text: json.str('text') ?? textOfContent(content),
      content: content,
      rowId: json.integer('row_id') ?? json.integer('id'),
      messageUid: json.text('message_uid'),
      timestamp: json.epoch('timestamp'),
      reasoning: json.text('reasoning') ?? json.text('reasoning_content'),
      toolCallId: json.text('tool_call_id'),
      toolName: json.text('tool_name') ?? json.text('name'),
      toolArguments: json.object('args'),
      toolContext: json.text('context'),
      toolCalls: [
        for (final call in json.objects('tool_calls'))
          HermesToolCall.fromJson(call),
      ],
      finishReason: json.text('finish_reason'),
      submissionId: metadata?.text('submission_id'),
      displayKind: json.text('display_kind'),
      raw: json,
    );
  }

  /// `user`, `assistant`, `tool` or `system`.
  final String role;

  /// What to show. Empty for an assistant row that only calls tools.
  final String text;

  /// The content as stored: a string or a list of parts.
  final Object? content;
  final int? rowId;
  final String? messageUid;
  final DateTime? timestamp;
  final String? reasoning;

  /// On a tool row, the call it answers.
  final String? toolCallId;
  final String? toolName;
  final JsonMap? toolArguments;
  final String? toolContext;
  final List<HermesToolCall> toolCalls;
  final String? finishReason;

  /// The id the sender gave to the prompt, which matches an optimistic bubble
  /// to its stored row.
  final String? submissionId;

  /// `hidden` for rows that must not be shown.
  final String? displayKind;
  final JsonMap raw;

  bool get isHidden => displayKind == 'hidden';

  /// The text of a content value: the string itself or its text parts.
  static String textOfContent(Object? content) => switch (content) {
    final String text => text,
    final List<Object?> parts => [
      for (final part in parts)
        if (part is String) part else ?asJsonMap(part)?.str('text'),
    ].join('\n'),
    _ => '',
  };
}

/// A tool call inside an assistant row, in the OpenAI shape Hermes stores.
final class HermesToolCall {
  const HermesToolCall({
    required this.id,
    required this.name,
    required this.arguments,
  });

  factory HermesToolCall.fromJson(JsonMap json) {
    final function = json.object('function') ?? json;
    final arguments = function['arguments'];
    return HermesToolCall(
      id: json.str('id') ?? '',
      name: function.str('name') ?? '',
      arguments:
          asJsonMap(arguments) ??
          tryDecodeJsonObject(arguments is String ? arguments : null) ??
          const {},
    );
  }

  final String id;
  final String name;

  /// Empty if the model wrote arguments that are not a JSON object.
  final JsonMap arguments;
}

/// One page of a transcript.
final class HermesTranscriptPage {
  const HermesTranscriptPage({
    required this.sessionId,
    required this.messages,
    this.nextCursor,
    this.hasMore = false,
    this.restarted = false,
  });

  final String sessionId;

  /// Oldest first.
  final List<HermesMessage> messages;

  /// Pass it back for the next page; null at the end.
  final String? nextCursor;
  final bool hasMore;

  /// The cursor no longer fitted the transcript and reading started over:
  /// replace what was loaded before.
  final bool restarted;
}
