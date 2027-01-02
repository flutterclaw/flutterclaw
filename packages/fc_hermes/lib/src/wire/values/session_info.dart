import 'package:fc_core/fc_core.dart';

import '../json_fields.dart';
import 'admission.dart';
import 'usage.dart';

/// What the server says about a session besides its messages.
///
/// `session.info` events are partial: a null field was not mentioned and keeps
/// its earlier value. Use [mergedWith] to apply one.
final class HermesSessionInfo {
  const HermesSessionInfo({
    this.model,
    this.provider,
    this.title,
    this.workspace,
    this.gitBranch,
    this.source,
    this.profile,
    this.reasoningEffort,
    this.reasoningEffortWire,
    this.isFast,
    this.isYolo,
    this.approvalMode,
    this.personality,
    this.terminalBackend,
    this.contextLength,
    this.contextSummaryAt,
    this.isRunning,
    this.turnStartedAt,
    this.startedAt,
    this.lastActiveAt,
    this.isArchived,
    this.authorityEpoch,
    this.executionGeneration,
    this.revision,
    this.queueHeld,
    this.pending,
    this.tools,
    this.usage,
    this.credentialWarning,
    this.serverVersion,
    this.messenger,
    this.raw = const {},
  });

  factory HermesSessionInfo.fromJson(JsonMap json) => HermesSessionInfo(
    model: json.text('model'),
    provider: json.text('provider'),
    title: json.text('title'),
    workspace: json.text('cwd'),
    gitBranch: json.text('branch'),
    source: json.text('source'),
    profile: json.text('profile_name'),
    reasoningEffort: json.text('reasoning_effort'),
    reasoningEffortWire: json.text('reasoning_effort_wire'),
    isFast: json.boolean('fast'),
    isYolo: json.boolean('yolo'),
    approvalMode: json.text('approval_mode'),
    personality: json.text('personality'),
    terminalBackend: json.text('terminal_backend'),
    contextLength: json.integer('context_length'),
    contextSummaryAt: json.integer('context_summary_at'),
    isRunning: json.boolean('running'),
    turnStartedAt: json.epoch('turn_started_at'),
    startedAt: json.epoch('started_at'),
    lastActiveAt: json.epoch('last_active_at'),
    isArchived: json.boolean('archived'),
    authorityEpoch: json.integer('authority_epoch'),
    executionGeneration: json.integer('execution_generation'),
    revision: json.integer('revision'),
    queueHeld: json.boolean('queue_held'),
    pending: json['pending'] is List
        ? [
            for (final item in json.objects('pending'))
              if (item.str('admission_id') != null)
                HermesAdmission.fromJson(item),
          ]
        : null,
    tools: json['tools'] is Map ? json.stringLists('tools') : null,
    usage: switch (json.object('usage')) {
      null => null,
      final usage => HermesUsage.fromJson(usage),
    },
    credentialWarning: json.text('credential_warning'),
    serverVersion: json.text('version'),
    messenger: json.object('deliver_to'),
    raw: json,
  );

  final String? model;
  final String? provider;
  final String? title;
  final String? workspace;
  final String? gitBranch;
  final String? source;
  final String? profile;
  final String? reasoningEffort;

  /// The level that is really sent, when it is not the chosen one or when
  /// nobody has chosen one.
  final String? reasoningEffortWire;
  final bool? isFast;

  /// The session runs every command without asking.
  final bool? isYolo;
  final String? approvalMode;
  final String? personality;
  final String? terminalBackend;
  final int? contextLength;

  /// The tokens at which the server summarizes older messages. Only the gateway
  /// of this app says it.
  final int? contextSummaryAt;
  final bool? isRunning;
  final DateTime? turnStartedAt;
  final DateTime? startedAt;
  final DateTime? lastActiveAt;
  final bool? isArchived;
  final int? authorityEpoch;
  final int? executionGeneration;
  final int? revision;
  final bool? queueHeld;
  final List<HermesAdmission>? pending;

  /// Tool names by toolset.
  final Map<String, List<String>>? tools;
  final HermesUsage? usage;
  final String? credentialWarning;
  final String? serverVersion;

  /// The chat of a messenger that the session is, with `channel`, `chat_type`
  /// and `name`. Only the gateway of this app says it.
  final JsonMap? messenger;
  final JsonMap raw;

  /// This info with every field [update] mentions replaced. A field sent as
  /// null replaces too, which is how the server clears a value.
  HermesSessionInfo mergedWith(HermesSessionInfo update) =>
      HermesSessionInfo.fromJson({...raw, ...update.raw});
}
