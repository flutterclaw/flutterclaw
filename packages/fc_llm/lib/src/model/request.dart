import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'content.dart';

/// Names a model at a configured provider, for example `openrouter` and
/// `anthropic/claude-sonnet-5.6`.
@immutable
final class ModelRef {
  const ModelRef(this.provider, this.model);

  /// Parses `provider/model`. Everything after the first slash is the model,
  /// because aggregator model ids contain slashes themselves.
  static ModelRef? tryParse(String text) {
    final slash = text.indexOf('/');
    if (slash <= 0 || slash == text.length - 1) return null;
    return ModelRef(text.substring(0, slash), text.substring(slash + 1));
  }

  /// Id of the provider in the user's configuration.
  final String provider;
  final String model;

  @override
  bool operator ==(Object other) =>
      other is ModelRef && other.provider == provider && other.model == model;

  @override
  int get hashCode => Object.hash(provider, model);

  @override
  String toString() => '$provider/$model';
}

/// How much the model should think before answering.
///
/// The names follow the Hermes `reasoning_effort` values. A transport maps a
/// level the model lacks to the nearest one it supports.
enum ReasoningEffort { none, minimal, low, medium, high, xhigh, max }

/// Who sets the pace of a conversation, which decides how long a prompt cache
/// is worth keeping.
enum CachePacing {
  /// A single request, such as a title: caching would only cost money.
  oneShot,

  /// Tool loops, cron jobs, channels and subagents: seconds between requests.
  machine,

  /// A person typing: minutes between requests.
  human,
}

/// What a request is for. Routes, budgets and logs depend on it.
enum LlmPurpose {
  turn,
  compaction,
  title,
  memoryReview,
  approvalReview,
  extraction,
}

@immutable
final class ToolSpec {
  const ToolSpec({
    required this.name,
    required this.description,
    required this.parameters,
  });

  final String name;
  final String description;

  /// JSON Schema of the arguments; always an object schema.
  final JsonMap parameters;
}

/// The system prompt in the two tiers that matter for prompt caching.
@immutable
final class SystemPrompt {
  const SystemPrompt({required this.stable, this.context = ''});

  const SystemPrompt.plain(String text) : this(stable: text);

  static const SystemPrompt none = SystemPrompt(stable: '');

  /// Identical for every session of the agent.
  final String stable;

  /// Fixed for the session but different between sessions: context files,
  /// memory, skills index, date line.
  final String context;

  String get full => context.isEmpty
      ? stable
      : stable.isEmpty
      ? context
      : '$stable\n\n$context';
}

/// One model call.
@immutable
final class LlmRequest {
  const LlmRequest({
    required this.models,
    required this.system,
    required this.messages,
    required this.cancel,
    this.sessionId,
    this.tools = const [],
    this.effort,
    this.maxOutputTokens,
    this.temperature,
    this.pacing = CachePacing.machine,
    this.purpose = LlmPurpose.turn,
    this.answeredBy = const {},
  }) : assert(models.length > 0, 'At least one model');

  /// The model to use, followed by the fallbacks the user chose, in order.
  final List<ModelRef> models;
  final SystemPrompt system;
  final List<LlmMessage> messages;

  /// Cancelling closes the connection at once; the stream then ends with an
  /// [Exception] whose reason is `cancelled`.
  final CancelToken cancel;

  /// Stable identifier used for provider-side cache affinity. Never contains
  /// anything about the user.
  final String? sessionId;

  /// Sorted by name and constant within a session, or prompt caches break.
  final List<ToolSpec> tools;

  /// Null leaves the provider's default.
  final ReasoningEffort? effort;
  final int? maxOutputTokens;
  final double? temperature;
  final CachePacing pacing;
  final LlmPurpose purpose;

  /// The providers that have answered since the work began that this request
  /// belongs to. Their addresses are right, so a connection to them that fails
  /// is waited for.
  final Set<String> answeredBy;

  /// The same request for an answer of at most [tokens].
  LlmRequest limitedTo(int tokens) => LlmRequest(
    models: models,
    system: system,
    messages: messages,
    cancel: cancel,
    sessionId: sessionId,
    tools: tools,
    effort: effort,
    maxOutputTokens: switch (maxOutputTokens) {
      final wanted? when wanted < tokens => wanted,
      _ => tokens,
    },
    temperature: temperature,
    pacing: pacing,
    purpose: purpose,
    answeredBy: answeredBy,
  );
}
