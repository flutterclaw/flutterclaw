import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:flutter/foundation.dart' show immutable;

/// A chat, a message or a routine as one line of JSON, for agents that wait in
/// the trash.
///
/// Whatever is missing or strange in a line gives a poorer chat and never an
/// error.
@immutable
final class SavedChat {
  const SavedChat({
    required this.id,
    required this.source,
    required this.title,
    required this.model,
    required this.effort,
    required this.contactName,
    required this.isPinned,
    required this.isArchived,
    required this.isHidden,
    this.place,
    this.after,
  });

  SavedChat.of(SessionRecord session, {String? after})
    : this(
        id: session.id,
        source: session.source,
        title: session.title,
        model: session.model,
        effort: session.effort,
        contactName: session.contactName,
        isPinned: session.isPinned,
        isArchived: session.isArchived,
        isHidden: session.isHidden,
        place: ChatPlace.of(session),
        after: after,
      );

  SavedChat.fromJson(JsonMap json)
    : this(
        id: json.str('id') ?? '',
        source: json.text('source') ?? SessionSource.app,
        title: json.text('title'),
        model: ModelRef.tryParse(json.str('model') ?? ''),
        effort: ReasoningEffort.values.asNameMap()[json.str('effort')],
        contactName: json.text('contact'),
        isPinned: json.flag('pinned'),
        isArchived: json.flag('archived'),
        isHidden: json.flag('hidden'),
        place: ChatPlace.fromJson(json.object('place') ?? const {}),
        after: json.text('after'),
      );

  /// The one it had.
  final String id;
  final String source;
  final String? title;
  final ModelRef? model;
  final ReasoningEffort? effort;
  final String? contactName;
  final bool isPinned;
  final bool isArchived;
  final bool isHidden;

  /// Where it goes on in a messenger.
  final ChatPlace? place;

  /// The chat whose place it took when somebody began a new one there.
  final String? after;

  JsonMap toJson() => withoutNulls({
    'id': id,
    'source': source,
    'title': title,
    'model': model?.toString(),
    'effort': effort?.name,
    'contact': contactName,
    'pinned': isPinned ? true : null,
    'archived': isArchived ? true : null,
    'hidden': isHidden ? true : null,
    'place': place?.toJson(),
    'after': after,
  });
}

/// The chat of a messenger that belongs to a conversation.
@immutable
final class ChatPlace {
  const ChatPlace({
    required this.key,
    required this.chatId,
    required this.chatType,
    required this.threadId,
  });

  static ChatPlace? of(SessionRecord session) => switch (session.key) {
    null => null,
    final key => ChatPlace(
      key: key,
      chatId: session.chatId,
      chatType: session.chatType,
      threadId: session.threadId,
    ),
  };

  static ChatPlace? fromJson(JsonMap json) => switch (json.text('key')) {
    null => null,
    final key => ChatPlace(
      key: key,
      chatId: json.str('chat'),
      chatType: json.str('type'),
      threadId: json.str('thread'),
    ),
  };

  /// `SessionRecord.key`, which names the agent.
  final String key;
  final String? chatId;
  final String? chatType;
  final String? threadId;

  JsonMap toJson() => withoutNulls({
    'key': key,
    'chat': chatId,
    'type': chatType,
    'thread': threadId,
  });
}

JsonMap messageToJson(MessageRecord message) => withoutNulls({
  'role': message.role,
  'at': message.at.epochSeconds,
  'text': message.text,
  'media': _orNull([
    for (final part in message.media)
      withoutNulls({
        'type': part.mimeType,
        'name': part.name,
        'sha256': part.blob.sha256,
        'bytes': part.blob.bytes,
      }),
  ]),
  'tool_calls': _orNull([
    for (final call in message.toolCalls)
      {'id': call.id, 'name': call.name, 'arguments': call.argumentsJson},
  ]),
  'tool_call_id': message.toolCallId,
  'tool_name': message.toolName,
  'error': message.isError ? true : null,
  'reasoning': message.reasoning,
  'finish': message.finish,
  'usage': message.usage?.toJson(),
  'kind': message.displayKind,
  'shown': message.displayText,
  'data': message.displayData.isEmpty ? null : message.displayData,
  'submission': message.submissionId,
  'external': message.externalId,
});

/// Null when the line is no message. [pathOf] tells where the file with a
/// SHA-256 is.
MessageRecord? messageFromJson(
  JsonMap json, {
  required String sessionId,
  required String Function(String sha256) pathOf,
}) {
  final role = json.str('role');
  final at = json.number('at');
  if (!const {'user', 'assistant', 'tool', 'system'}.contains(role) ||
      at == null) {
    return null;
  }
  final usage = json.object('usage');
  return MessageRecord(
    id: 0,
    sessionId: sessionId,
    role: role!,
    at: dateTimeFromEpochSeconds(at),
    text: json.str('text') ?? '',
    media: [
      for (final part in json.objects('media'))
        if (part.str('sha256') case final sha256?
            when RegExp(r'^[0-9a-f]{64}$').hasMatch(sha256))
          MediaPart(
            mimeType: part.str('type') ?? 'application/octet-stream',
            name: part.str('name'),
            blob: BlobRef(
              path: pathOf(sha256),
              sha256: sha256,
              bytes: part.integer('bytes') ?? 0,
            ),
          ),
    ],
    toolCalls: [
      for (final call in json.objects('tool_calls'))
        ToolCallPart(
          id: call.str('id') ?? '',
          name: call.str('name') ?? '',
          argumentsJson: call.str('arguments') ?? '{}',
        ),
    ],
    toolCallId: json.str('tool_call_id'),
    toolName: json.str('tool_name'),
    isError: json.flag('error'),
    reasoning: json.str('reasoning'),
    finish: json.str('finish'),
    usage: usage == null ? null : LlmUsage.fromJson(usage),
    displayKind: json.str('kind'),
    displayText: json.str('shown'),
    displayData: json.object('data') ?? const {},
    submissionId: json.str('submission'),
    externalId: json.str('external'),
  );
}

JsonMap routineToJson(CronJob job) => withoutNulls({
  // For the routines that wait for this one.
  'id': job.id,
  'name': job.name,
  'prompt': job.prompt,
  'schedule': job.schedule.toJson(),
  'paused': job.state == CronJobState.paused ? true : null,
  'deliver': job.deliver?.toJson(),
  'model': job.model?.toString(),
  'effort': job.effort?.name,
  'toolsets': job.toolsets,
  'skills': _orNull(job.skills),
  'repeat': job.repeatLimit,
});

/// Null when its schedule cannot be read.
CronDraft? routineFromJson(JsonMap json, {required String agentId}) {
  final schedule = CronSchedule.tryParse(json.object('schedule') ?? const {});
  final prompt = json.text('prompt');
  if (schedule == null || prompt == null) return null;
  final deliver = json.object('deliver');
  return CronDraft(
    agentId: agentId,
    name: json.text('name'),
    prompt: prompt,
    schedule: schedule,
    deliver: deliver == null ? null : DeliveryTarget.fromJson(deliver),
    model: ModelRef.tryParse(json.str('model') ?? ''),
    effort: ReasoningEffort.values.asNameMap()[json.str('effort')],
    toolsets: json['toolsets'] == null ? null : json.strings('toolsets'),
    skills: json.strings('skills'),
    repeatLimit: json.integer('repeat'),
  );
}

List<Object?>? _orNull(List<Object?> list) => list.isEmpty ? null : list;
