import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'system.dart';

/// Which part of the gateway asks.
enum ApprovalKind {
  /// A command is to be run.
  exec('exec'),

  /// A plugin is about to do something.
  plugin('plugin'),

  /// The settings of the gateway are to be changed, by its own assistant or on
  /// behalf of an agent.
  systemAgent('openclaw');

  const ApprovalKind(this.prefix);

  /// What the names of the methods and events about this kind begin with.
  final String prefix;
}

/// The answers the gateway understands.
enum ApprovalDecision {
  allowOnce('allow-once'),
  allowAlways('allow-always'),
  deny('deny');

  const ApprovalDecision(this.wire);

  static ApprovalDecision? tryParse(String? wire) =>
      values.where((d) => d.wire == wire).firstOrNull;

  final String wire;
}

/// A question whether an agent may do something.
@immutable
final class ApprovalRequest {
  const ApprovalRequest({
    required this.id,
    required this.kind,
    required this.title,
    required this.decisions,
    required this.expiresAt,
    this.command,
    this.cwd,
    this.host,
    this.nodeId,
    this.description,
    this.warning,
    this.severity,
    this.toolName,
    this.agentId,
    this.sessionKey,
    this.runId,
    this.toolCallId,
    this.createdAt,
  });

  /// Decodes a list entry or the payload of a `requested` event; null without
  /// an id.
  static ApprovalRequest? tryParse(JsonMap json, ApprovalKind kind) {
    final id = json.text('id');
    if (id == null) return null;
    final request = json.object('request') ?? const {};
    // The other kinds repeat their description there, or have nothing.
    final command = kind == ApprovalKind.exec ? request.text('command') : null;
    return ApprovalRequest(
      id: id,
      kind: kind,
      title: request.text('title') ?? command ?? '',
      command: command,
      cwd: request.text('cwd'),
      host: request.text('host'),
      nodeId: request.text('nodeId'),
      description: request.text('description') ?? request.text('detail'),
      warning: request.text('warningText'),
      severity: request.text('severity'),
      toolName: request.text('toolName'),
      decisions: _decisions(request),
      agentId: request.text('agentId'),
      sessionKey: request.text('sessionKey'),
      runId: request.text('runId'),
      toolCallId: request.text('toolCallId'),
      createdAt: readMs(json, 'createdAtMs'),
      expiresAt: readMs(json, 'expiresAtMs'),
    );
  }

  final String id;
  final ApprovalKind kind;

  /// What to show first: the command, or a title by who asks.
  final String title;
  final String? command;
  final String? cwd;

  /// Where the command would run: `gateway`, `sandbox` or `node`.
  final String? host;
  final String? nodeId;
  final String? description;

  /// The gateway's warning about this command, in English.
  final String? warning;
  final String? severity;
  final String? toolName;

  /// The answers allowed here. Offer no others.
  final Set<ApprovalDecision> decisions;
  final String? agentId;
  final String? sessionKey;
  final String? runId;
  final String? toolCallId;
  final DateTime? createdAt;

  /// Afterwards the gateway refuses the action by itself.
  final DateTime? expiresAt;

  static Set<ApprovalDecision> _decisions(JsonMap request) {
    final unavailable = request.strings('unavailableDecisions');
    final allowed = request['allowedDecisions'] is List
        ? request.strings('allowedDecisions')
        : [for (final d in ApprovalDecision.values) d.wire];
    return {
      for (final wire in allowed)
        if (!unavailable.contains(wire)) ?ApprovalDecision.tryParse(wire),
      // Saying no must always be possible.
      ApprovalDecision.deny,
    };
  }
}
