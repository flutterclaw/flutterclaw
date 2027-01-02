import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:sqlite3/sqlite3.dart';

import '../api/channel.dart';
import '../api/cron.dart';
import '../api/message_change.dart';
import '../api/principal.dart';
import '../api/prompt.dart';
import '../api/session.dart';

/// Reads typed values from a row. A column of the wrong type is a bug, so these
/// cast instead of guessing.
extension RowRead on Row {
  String str(String column) => this[column] as String;

  String? strOrNull(String column) => this[column] as String?;

  int integer(String column) => this[column] as int;

  int? integerOrNull(String column) => this[column] as int?;

  bool flag(String column) => this[column] as int != 0;

  double? realOrNull(String column) => (this[column] as num?)?.toDouble();

  DateTime time(String column) => dateTimeFromEpochSeconds(this[column] as num);

  DateTime? timeOrNull(String column) => switch (this[column]) {
    final num seconds => dateTimeFromEpochSeconds(seconds),
    _ => null,
  };
}

ReasoningEffort? effortFromDb(String? name) =>
    name == null ? null : ReasoningEffort.values.asNameMap()[name];

List<String> stringsFromJson(String? text) => text == null
    ? const []
    : [
        for (final value in jsonDecode(text) as List<Object?>)
          if (value is String) value,
      ];

String? encodeToolCalls(List<ToolCallPart> calls) => calls.isEmpty
    ? null
    : jsonEncode([
        for (final call in calls)
          {'id': call.id, 'name': call.name, 'arguments': call.argumentsJson},
      ]);

List<ToolCallPart> decodeToolCalls(String? text) => text == null
    ? const []
    : [
        for (final item in jsonDecode(text) as List<Object?>)
          if (asJsonMap(item) case final json?)
            ToolCallPart(
              id: json.requireStr('id'),
              name: json.requireStr('name'),
              argumentsJson: json.str('arguments') ?? '{}',
            ),
      ];

JsonMap principalToJson(Principal principal) => {
  'id': principal.id,
  'surface': principal.surface.name,
  'label': principal.label,
  'can_approve': principal.canApprove,
  'can_administer': principal.canAdminister,
  if (principal.isOwnerInGroup) 'owner_in_group': true,
};

/// An unknown surface reads as a group, which may do the least.
Principal principalFromJson(JsonMap json) => Principal(
  id: json.requireStr('id'),
  surface: Surface.values.asNameMap()[json.str('surface')] ?? Surface.group,
  label: json.str('label') ?? '',
  canApprove: json.flag('can_approve'),
  canAdminister: json.flag('can_administer'),
  isOwnerInGroup: json.flag('owner_in_group'),
);

LlmUsage usageFromRow(Row row) => LlmUsage(
  input: row.integer('input_tokens'),
  output: row.integer('output_tokens'),
  cacheRead: row.integer('cache_read_tokens'),
  cacheWrite: row.integer('cache_write_tokens'),
  reasoning: row.integer('reasoning_tokens'),
  calls: row.integer('api_call_count'),
);

CronRun cronRunFromRow(Row row) => CronRun(
  id: row.str('id'),
  jobId: row.str('job_id'),
  scheduledFor: row.time('scheduled_for'),
  status: row.str('status'),
  startedAt: row.timeOrNull('started_at'),
  endedAt: row.timeOrNull('ended_at'),
  isManual: row.flag('is_manual'),
  sessionId: row.strOrNull('session_id'),
  summary: row.strOrNull('summary'),
  error: row.strOrNull('error'),
  isUnread: row.flag('unread'),
);

CronJob cronJobFromRow(Row row) => CronJob(
  id: row.str('id'),
  agentId: row.str('profile_name'),
  name: row.str('name'),
  prompt: row.str('prompt'),
  schedule: CronSchedule.tryParse(
    tryDecodeJsonObject(row.str('schedule')) ?? const {},
  )!,
  state: CronJobState.values.byName(row.str('state')),
  deliver: switch (row.strOrNull('deliver')) {
    final text? => DeliveryTarget.fromJson(tryDecodeJsonObject(text)!),
    null => null,
  },
  model: ModelRef.tryParse(row.strOrNull('model') ?? ''),
  effort: effortFromDb(row.strOrNull('reasoning_effort')),
  toolsets: switch (row.strOrNull('toolsets')) {
    final text? => stringsFromJson(text),
    null => null,
  },
  skills: stringsFromJson(row.strOrNull('skills')),
  repeatLimit: row.integerOrNull('repeat_limit'),
  runCount: row.integer('run_count'),
  nextRunAt: row.timeOrNull('next_run_at'),
  lastRunAt: row.timeOrNull('last_run_at'),
  lastStatus: row.strOrNull('last_status'),
  lastError: row.strOrNull('last_error'),
  lastSessionId: row.strOrNull('last_session_id'),
  originSessionId: row.strOrNull('origin_session_id'),
  createdAt: row.time('created_at'),
  lastChange: switch (row.strOrNull('changed_by')) {
    final by? => CronChange(
      by: by,
      label: row.str('changed_by_label'),
      at: row.time('changed_at'),
    ),
    null => null,
  },
  unreadCount: row.integer('unread_count'),
  revision: row.integer('revision'),
);

Admission admissionFromRow(Row row, {bool wasDuplicate = false}) {
  final payload = tryDecodeJsonObject(row.str('payload_json')) ?? const {};
  return Admission(
    id: row.str('admission_id'),
    sessionId: row.str('target_session_id'),
    agentId: row.str('profile_name'),
    submissionId: row.str('request_id'),
    principalId: row.str('principal_id'),
    sequence: row.integer('seq'),
    status: AdmissionStatus.values.byName(row.str('status')),
    outcome: switch (row.strOrNull('outcome')) {
      final name? => AdmissionOutcome.values.asNameMap()[name],
      null => null,
    },
    text: payload.str('text') ?? '',
    displayText: payload.str('display'),
    authorityEpoch: row.integer('owner_epoch'),
    generation: row.integerOrNull('generation'),
    startedAt: row.timeOrNull('started_at'),
    isHidden: payload.flag('hidden'),
    wasDuplicate: wasDuplicate,
  );
}

/// Converts between rows and models.
///
/// Absolute paths never reach the database: iOS moves the app's container on
/// every update. Media are named by their hash, and directories inside [home]
/// are stored as `~/…`.
final class StoreCodec {
  const StoreCodec(this.home);

  /// The data directory, without a trailing slash.
  final String home;

  String mediaPath(String sha256) =>
      '$home/media/${sha256.substring(0, 2)}/$sha256';

  String? encodePath(String? path) => path == null
      ? null
      : path == home
      ? '~'
      : path.startsWith('$home/')
      ? '~${path.substring(home.length)}'
      : path;

  String? decodePath(String? path) => path == null
      ? null
      : path == '~' || path.startsWith('~/')
      ? '$home${path.substring(1)}'
      : path;

  BlobRef _blob(JsonMap json) {
    final sha256 = json.requireStr('sha256');
    return BlobRef(
      path: mediaPath(sha256),
      sha256: sha256,
      bytes: json.integer('bytes') ?? 0,
    );
  }

  JsonMap mediaToJson(MediaPart part) => withoutNulls({
    'mime': part.mimeType,
    'sha256': part.blob.sha256,
    'bytes': part.blob.bytes,
    'name': part.name,
    'voice': part.isVoiceNote ? true : null,
    'transcript': part.transcript,
    'refusal': part.refusal,
    // With its hash under the same name as above, by which the housekeeping
    // finds what is still needed.
    'copy': switch (part.modelCopy) {
      null => null,
      final copy => {'sha256': copy.sha256, 'bytes': copy.bytes},
    },
  });

  MediaPart mediaFromJson(JsonMap json) => MediaPart(
    mimeType: json.requireStr('mime'),
    name: json.str('name'),
    blob: _blob(json),
    isVoiceNote: json.flag('voice'),
    transcript: json.str('transcript'),
    refusal: json.str('refusal'),
    modelCopy: switch (json.object('copy')) {
      null => null,
      final copy => _blob(copy),
    },
  );

  String? encodeMedia(List<MediaPart> media) => media.isEmpty
      ? null
      : jsonEncode([for (final part in media) mediaToJson(part)]);

  List<MediaPart> decodeMedia(String? text) => text == null
      ? const []
      : [
          for (final item in jsonDecode(text) as List<Object?>)
            if (asJsonMap(item) case final json?) mediaFromJson(json),
        ];

  JsonMap attachmentToJson(Attachment attachment) => {
    'id': attachment.id,
    'name': attachment.name,
    'mime': attachment.mimeType,
    'sha256': attachment.blob.sha256,
    'bytes': attachment.blob.bytes,
    if (attachment.isVoiceNote) 'voice': true,
    'transcript': ?attachment.transcript,
  };

  Attachment attachmentFromJson(JsonMap json) => Attachment(
    id: json.requireStr('id'),
    name: json.requireStr('name'),
    mimeType: json.requireStr('mime'),
    blob: _blob(json),
    isVoiceNote: json.flag('voice'),
    transcript: json.str('transcript'),
  );

  JsonMap submissionToJson(PromptSubmission prompt) => withoutNulls({
    'text': prompt.text,
    'attachments': prompt.attachments.isEmpty
        ? null
        : [for (final a in prompt.attachments) attachmentToJson(a)],
    'context': prompt.context,
    'model': prompt.model?.toString(),
    'effort': prompt.effort?.name,
    'hidden': prompt.isHidden ? true : null,
    'external_id': prompt.externalId,
    'author': prompt.authorName,
    'max_turns': prompt.maxTurns,
    'deliver': prompt.deliver?.toJson(),
    'deliver_approved': prompt.isDeliveryApproved ? true : null,
    'display': prompt.displayText,
  });

  PromptSubmission submissionFromJson(
    JsonMap json, {
    required String sessionId,
    required String submissionId,
  }) => PromptSubmission(
    sessionId: sessionId,
    submissionId: submissionId,
    text: json.str('text') ?? '',
    attachments: [
      for (final item in json.objects('attachments')) attachmentFromJson(item),
    ],
    context: json.str('context'),
    model: ModelRef.tryParse(json.str('model') ?? ''),
    effort: effortFromDb(json.str('effort')),
    isHidden: json.flag('hidden'),
    externalId: json.str('external_id'),
    authorName: json.str('author'),
    maxTurns: json.integer('max_turns'),
    deliver: switch (json.object('deliver')) {
      final target? => DeliveryTarget.fromJson(target),
      null => null,
    },
    isDeliveryApproved: json.flag('deliver_approved'),
    displayText: json.str('display'),
  );

  JsonMap outgoingToJson(OutgoingMessage message) => withoutNulls({
    'target': message.target.toJson(),
    'text': message.text,
    'media': message.media.isEmpty
        ? null
        : [for (final part in message.media) mediaToJson(part)],
    'silent': message.isSilent ? true : null,
    'change': message.change?.toJson(),
    'approved': message.isApproved ? true : null,
    'by_app': message.isByApp ? true : null,
    'only_for': message.onlyFor,
  });

  OutgoingMessage outgoingFromJson(JsonMap json) => OutgoingMessage(
    target: DeliveryTarget.fromJson(json.object('target')!),
    text: json.str('text') ?? '',
    media: [for (final item in json.objects('media')) mediaFromJson(item)],
    isSilent: json.flag('silent'),
    change: switch (json.object('change')) {
      final change? => MessageChange.fromJson(change),
      null => null,
    },
    isApproved: json.flag('approved'),
    isByApp: json.flag('by_app'),
    onlyFor: json.str('only_for'),
  );

  SessionRecord sessionFromRow(Row row) {
    final lastReplyAt = row.realOrNull('last_reply_at');
    final lastReadAt = row.realOrNull('last_read_at');
    return SessionRecord(
      id: row.str('id'),
      agentId: row.str('profile_name'),
      source: row.str('source'),
      key: row.strOrNull('session_key'),
      title: row.strOrNull('title'),
      titleIsAutomatic: row.strOrNull('title_source') == 'auto',
      preview: row.str('preview'),
      model: ModelRef.tryParse(row.strOrNull('model') ?? ''),
      effort: effortFromDb(row.strOrNull('reasoning_effort')),
      startedAt: row.time('started_at'),
      lastActivityAt: row.time('last_activity_at'),
      endedAt: row.timeOrNull('ended_at'),
      endReason: row.strOrNull('end_reason'),
      messageCount: row.integer('message_count'),
      toolCallCount: row.integer('tool_call_count'),
      usage: usageFromRow(row),
      contextTokens: row.integer('context_tokens'),
      costUsd: row.realOrNull('estimated_cost_usd'),
      workspace: decodePath(row.strOrNull('cwd')),
      projectId: row.strOrNull('project_id'),
      parentId: row.strOrNull('parent_session_id'),
      rootId: row.strOrNull('root_session_id'),
      chatId: row.strOrNull('chat_id'),
      chatType: row.strOrNull('chat_type'),
      threadId: row.strOrNull('thread_id'),
      contactName: row.strOrNull('display_name'),
      isPinned: row.flag('pinned'),
      isArchived: row.flag('archived'),
      isHidden: row.flag('hidden'),
      lastReadAt: row.timeOrNull('last_read_at'),
      isUnread:
          row.flag('marked_unread') ||
          (lastReplyAt != null &&
              (lastReadAt == null || lastReadAt < lastReplyAt)),
      turnStartedAt: row.timeOrNull('turn_started_at'),
      failedAt: row.timeOrNull('failed_at'),
      revision: row.integer('runtime_revision'),
      generation: row.integer('runtime_generation'),
    );
  }

  MessageRecord messageFromRow(Row row) => MessageRecord(
    id: row.integer('id'),
    sessionId: row.str('session_id'),
    role: row.str('role'),
    text: row.str('content'),
    media: decodeMedia(row.strOrNull('media')),
    toolCalls: decodeToolCalls(row.strOrNull('tool_calls')),
    toolCallId: row.strOrNull('tool_call_id'),
    toolName: row.strOrNull('tool_name'),
    isError: row.flag('is_error'),
    reasoning: row.strOrNull('reasoning'),
    displayKind: row.strOrNull('display_kind'),
    displayText: row.strOrNull('display_text'),
    displayData: switch (row.strOrNull('display_metadata')) {
      final text? => tryDecodeJsonObject(text) ?? const {},
      null => const {},
    },
    at: row.time('timestamp'),
    isActive: row.flag('active'),
    isCompacted: row.flag('compacted'),
    finish: row.strOrNull('finish_reason'),
    submissionId: row.strOrNull('submission_id'),
    externalId: row.strOrNull('platform_message_id'),
    authorName: row.strOrNull('author_name'),
    turnId: row.strOrNull('turn_id'),
    usage: switch (row.strOrNull('usage')) {
      final text? => LlmUsage.fromJson(tryDecodeJsonObject(text) ?? const {}),
      null => null,
    },
  );

  Delivery deliveryFromRow(Row row) => Delivery(
    id: row.str('id'),
    message: outgoingFromJson(tryDecodeJsonObject(row.str('message_json'))!),
    status: DeliveryStatus.values.byName(row.str('status')),
    sessionId: row.strOrNull('session_id'),
    admissionId: row.strOrNull('admission_id'),
    attempts: row.integer('attempts'),
    nextAttemptAt: row.timeOrNull('next_attempt_at'),
    externalIds: stringsFromJson(row.strOrNull('external_ids')),
    error: row.strOrNull('error'),
    createdAt: row.time('created_at'),
    updatedAt: row.time('updated_at'),
  );
}
