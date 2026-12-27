import 'package:fc_core/fc_core.dart';

import '../json_fields.dart';

/// An installed skill.
final class HermesSkill {
  const HermesSkill({
    required this.name,
    this.description,
    this.category,
    this.isEnabled = true,
    this.isLocked = false,
    this.origin,
    this.path,
    this.usage = 0,
  });

  factory HermesSkill.fromJson(JsonMap json) => HermesSkill(
    name: json.requireStr('name'),
    description: json.text('description'),
    category: json.text('category'),
    isEnabled: json.flag('enabled', orElse: true),
    isLocked: json.flag('locked'),
    origin: json.text('provenance'),
    path: json.text('path'),
    usage: json.integer('usage') ?? 0,
  );

  final String name;
  final String? description;
  final String? category;
  final bool isEnabled;

  /// The agent may not edit it.
  final bool isLocked;

  /// `bundled`, `user`, `hub`, …
  final String? origin;
  final String? path;
  final int usage;
}

/// A group of tools that is switched on and off together.
final class HermesToolset {
  const HermesToolset({
    required this.name,
    this.label,
    this.description,
    this.isEnabled = false,
    this.isConfigured = true,
    this.tools = const [],
    this.toolCount = 0,
  });

  factory HermesToolset.fromJson(JsonMap json) {
    final tools = json.strings('tools');
    return HermesToolset(
      name: json.requireStr('name'),
      label: json.text('label'),
      description: json.text('description'),
      isEnabled: json.flag('enabled'),
      isConfigured: json.flag('configured', orElse: true),
      tools: tools,
      toolCount: json.integer('tool_count') ?? tools.length,
    );
  }

  final String name;
  final String? label;
  final String? description;
  final bool isEnabled;

  /// False if it needs a key or a program that is missing.
  final bool isConfigured;
  final List<String> tools;
  final int toolCount;
}

/// An MCP server the agent can use.
final class HermesMcpServer {
  const HermesMcpServer({
    required this.name,
    this.transport,
    this.status,
    this.isEnabled = true,
    this.needsSignIn = false,
    this.toolCount,
    this.url,
    this.error,
  });

  factory HermesMcpServer.fromJson(JsonMap json) => HermesMcpServer(
    name: json.requireStr('name'),
    transport: json.text('transport'),
    status: json.text('status'),
    isEnabled: json.boolean('enabled') ?? !json.flag('disabled'),
    needsSignIn: json.flag('needs_auth'),
    toolCount: json.integer('tools') ?? json.integer('tool_count'),
    url: json.text('url'),
    error: json.text('error'),
  );

  final String name;
  final String? transport;

  /// `connected`, `connecting`, `failed`, `lazy`, …
  final String? status;
  final bool isEnabled;
  final bool needsSignIn;
  final int? toolCount;
  final String? url;
  final String? error;
}

/// A background process started by a session.
final class HermesProcess {
  const HermesProcess({
    required this.id,
    this.command,
    this.status,
    this.startedAt,
    this.exitCode,
    this.outputTail,
  });

  factory HermesProcess.fromJson(JsonMap json) => HermesProcess(
    id: json.requireStr('session_id'),
    command: json.text('command'),
    status: json.text('status'),
    startedAt: json.epoch('started_epoch'),
    exitCode: json.integer('exit_code'),
    outputTail: json.text('output_tail') ?? json.text('output_preview'),
  );

  /// Called `session_id` on the wire, but it names the process.
  final String id;
  final String? command;
  final String? status;
  final DateTime? startedAt;
  final int? exitCode;
  final String? outputTail;
}

/// A value of the server's configuration.
final class HermesConfigValue {
  const HermesConfigValue({
    required this.key,
    this.value,
    this.scope,
    this.warning,
    this.confirmation,
    this.raw = const {},
  });

  factory HermesConfigValue.fromJson(JsonMap json, {required String key}) =>
      HermesConfigValue(
        key: json.str('key') ?? key,
        value: json['value'],
        scope: json.text('scope'),
        warning: json.text('warning'),
        confirmation: json.flag('confirm_required')
            ? json.str('confirm_message') ?? ''
            : null,
        raw: json,
      );

  final String key;

  /// A string or a boolean.
  final Object? value;
  final String? scope;
  final String? warning;

  /// Set if nothing was changed yet because the user must agree first.
  final String? confirmation;
  final JsonMap raw;
}

/// How the context window of a session is spent.
final class HermesContextBreakdown {
  const HermesContextBreakdown({
    required this.parts,
    this.used,
    this.length,
    this.isEstimate = false,
  });

  factory HermesContextBreakdown.fromJson(JsonMap json) =>
      HermesContextBreakdown(
        parts: [
          for (final item in json.objects('categories'))
            HermesContextPart(
              id: item.str('id') ?? '',
              label: item.str('label') ?? '',
              tokens: item.integer('tokens') ?? 0,
            ),
        ],
        used: json.integer('context_used'),
        length: json.integer('context_max'),
        isEstimate: json.flag('context_estimated'),
      );

  final List<HermesContextPart> parts;
  final int? used;
  final int? length;
  final bool isEstimate;
}

/// One kind of content in the context window.
final class HermesContextPart {
  const HermesContextPart({
    required this.id,
    required this.label,
    required this.tokens,
  });

  final String id;
  final String label;
  final int tokens;
}

/// The spending limit of the account behind the server.
final class HermesUsageBars {
  const HermesUsageBars({
    required this.isAvailable,
    this.planName,
    this.status,
    this.spendable,
    this.planUsedFraction,
    this.topupUsedFraction,
  });

  factory HermesUsageBars.fromJson(JsonMap json) => HermesUsageBars(
    isAvailable: json.flag('available'),
    planName: json.text('plan_name'),
    status: json.text('status'),
    spendable: json.text('total_spendable_display'),
    planUsedFraction: json.object('plan_bar')?.number('fill_fraction'),
    topupUsedFraction: json.object('topup_bar')?.number('fill_fraction'),
  );

  /// False for servers without an account that has limits.
  final bool isAvailable;
  final String? planName;
  final String? status;

  /// The remaining amount, ready to show.
  final String? spendable;
  final double? planUsedFraction;
  final double? topupUsedFraction;
}

/// A file the server stored for a prompt.
final class HermesAttachment {
  const HermesAttachment({
    required this.path,
    required this.mimeType,
    this.name,
    this.bytes,
    this.width,
    this.height,
    this.referenceText,
    this.stagedUpload,
  });

  /// Where the file lives on the server; sent with the prompt.
  final String path;
  final String mimeType;
  final String? name;
  final int? bytes;
  final int? width;
  final int? height;

  /// For files that are mentioned in the prompt instead of attached to it: the
  /// text to put there.
  final String? referenceText;

  /// Proof of an upload that is not yet given to a session. Opaque.
  final Object? stagedUpload;

  JsonMap toWire() => {'path': path, 'mime': mimeType};
}
