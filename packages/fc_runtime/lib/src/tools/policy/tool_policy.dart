import 'package:fc_core/fc_core.dart';

import '../../api/agent.dart';
import '../../api/catalog.dart';
import '../../api/event.dart';
import '../../api/interaction.dart';
import '../../api/principal.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../pipeline/shown_text.dart';
import '../tool_traits.dart';
import 'argument_names.dart';
import 'command_guard.dart';
import 'glob.dart';
import 'session_state.dart';
import 'surface_policy.dart';
import 'surface_resolver.dart';
import 'tool_rules.dart';

/// What the policy says about one call.
sealed class PolicyDecision {
  const PolicyDecision();
}

final class CallAllowed extends PolicyDecision {
  const CallAllowed(this.risk);

  final ToolRisk risk;
}

final class CallRefused extends PolicyDecision {
  const CallRefused(this.reason);

  /// A full sentence for the model.
  final String reason;
}

/// Somebody has to agree first.
final class CallNeedsApproval extends PolicyDecision {
  const CallNeedsApproval({
    required this.risk,
    required this.action,
    required this.choices,
    required this.mayBeReviewed,
  });

  final ToolRisk risk;
  final ToolActionSummary action;
  final List<ApprovalChoice> choices;

  /// Whether a second model may decide instead of the user.
  final bool mayBeReviewed;
}

/// Decides whether a call may run. The order is that of
/// `docs/architecture/security.md`: a refusal can come from any step, a
/// permission only from the end.
final class ToolPolicy {
  ToolPolicy(this._kernel, this._states);

  final Kernel _kernel;
  final ToolSessionStates _states;

  ToolRules get _rules =>
      ToolRules.parse(_kernel.config.value('approvals.tools'));

  /// Whether a call of [tool] could ever run for [by]. Tools that would always
  /// be refused are not shown to the model at all. [toolsets] are those named
  /// for a job, which allows them.
  bool mayOffer(
    Tool tool,
    AgentProfile agent,
    Principal by, {
    String? sessionId,
    Set<String>? toolsets,
  }) {
    final descriptor = tool.descriptor;
    final origin = originOf(_kernel, by, sessionId);
    if (_excluded(tool, agent, by, origin, sessionId: sessionId) != null) {
      return false;
    }
    if (!_isNamed(tool, toolsets)) return false;
    final rules = _rules;
    if (rules.effectOn(descriptor) == RuleEffect.deny) return false;
    final risk = _riskFor(
      origin,
      tool,
      tool is HasVariableRisk
          ? (tool as HasVariableRisk).lowestRisk
          : descriptor.risk,
    );
    switch (policyOf(origin.surface, risk)) {
      case PolicyAnswer.allow:
        return true;
      case PolicyAnswer.deny:
        return false;
      case PolicyAnswer.onlyIfAllowed:
        return rules.mayAllow(descriptor) ||
            _hasStoredRule(agent.id, tool.name) ||
            (toolsets?.contains(descriptor.toolset) ?? false) ||
            _isNamedForRoutine(tool, origin);
      case PolicyAnswer.ask:
        if (_kernel.interactions.canAsk(by)) return true;
        return origin.isOwner &&
            risk != ToolRisk.spend &&
            (agent.approvalMode != ApprovalMode.manual ||
                rules.mayAllow(descriptor) ||
                _hasStoredRule(agent.id, tool.name));
    }
  }

  /// Decides about a call.
  PolicyDecision decide(
    Tool tool,
    JsonMap arguments,
    ToolContext context, {
    required AgentProfile agent,
  }) {
    final by = context.principal;
    final origin = originOf(_kernel, by, context.sessionId);
    final excluded = _excluded(
      tool,
      agent,
      by,
      origin,
      sessionId: context.sessionId,
    );
    if (excluded != null) return CallRefused(excluded);

    final rule = _rules.effectOn(
      tool.descriptor,
      arguments,
      argumentNames(tool, arguments, context),
    );
    if (rule == RuleEffect.deny) {
      return CallRefused('The user does not allow ${tool.name}.');
    }

    // The floor holds in every mode and for everybody, so it comes before
    // anything that could allow the call.
    var findings = const <CommandFinding>[];
    if (tool is RunsShellCommands) {
      final runner = tool as RunsShellCommands;
      final command = runner.commandOf(arguments);
      if (command != null) {
        if (_isDeniedCommand(command)) {
          return const CallRefused('The user does not allow this command.');
        }
        switch (judgeCommand(
          command,
          directory: runner.directoryOf(arguments),
        )) {
          case CommandForbidden(:final reason):
            return CallRefused('This command was blocked: $reason.');
          case CommandRisky(findings: final found):
            findings = found;
          case CommandFine():
        }
      }
    }

    final state = _states.of(context.sessionId);
    final isUntrusted = _isUntrusted(context, origin);
    if (!isUntrusted) {
      findings = [
        for (final finding in findings)
          if (!finding.onlyAfterUntrusted) finding,
      ];
    }

    final risk = _riskFor(origin, tool, tool.riskOf(arguments));
    final table = policyOf(origin.surface, risk);
    if (table == PolicyAnswer.deny) {
      return CallRefused(_notFromHere(tool.name, origin.surface));
    }
    final action = _describe(tool, arguments, findings, isUntrusted: false);
    final isRememberable = risk != ToolRisk.spend && action.scope != null;
    final hasStoredAnswer =
        isRememberable &&
        rule != RuleEffect.ask &&
        (state.isGranted(tool.name, action.scope!) ||
            ((origin.isOwner || origin.surface == Surface.scheduled) &&
                _kernel.store.rules.allows(
                  agentId: agent.id,
                  toolName: tool.name,
                  scope: action.scope!,
                  now: _kernel.now,
                )));
    final isUserRule =
        rule == RuleEffect.allow &&
        risk != ToolRisk.spend &&
        (origin.isOwner || origin.surface == Surface.scheduled);

    if (table == PolicyAnswer.onlyIfAllowed &&
        !hasStoredAnswer &&
        !isUserRule &&
        !_isNamedForRoutine(tool, origin)) {
      return CallRefused(
        'Nobody is here to allow ${tool.name}. The user can allow it for this '
        'routine in its settings.',
      );
    }

    final needsFreshAnswer =
        isUntrusted &&
        (isSensitiveAfterUntrusted(risk) ||
            findings.any((finding) => finding.onlyAfterUntrusted));
    final asks =
        table == PolicyAnswer.ask ||
        rule == RuleEffect.ask ||
        findings.isNotEmpty;
    if (!needsFreshAnswer &&
        (!asks || hasStoredAnswer || (isUserRule && rule != RuleEffect.ask))) {
      return CallAllowed(risk);
    }

    final mayUseMode =
        origin.isOwner && risk != ToolRisk.spend && rule != RuleEffect.ask;
    if (mayUseMode && agent.approvalMode == ApprovalMode.off) {
      return CallAllowed(risk);
    }

    return CallNeedsApproval(
      risk: risk,
      action: needsFreshAnswer
          ? _describe(tool, arguments, findings, isUntrusted: true)
          : action,
      choices: [
        ApprovalChoice.once,
        if (isRememberable && !needsFreshAnswer && rule != RuleEffect.ask) ...[
          ApprovalChoice.session,
          if (origin.isOwner) ApprovalChoice.always,
        ],
        ApprovalChoice.deny,
      ],
      mayBeReviewed:
          mayUseMode &&
          !needsFreshAnswer &&
          agent.approvalMode == ApprovalMode.smart,
    );
  }

  /// Remembers an answer. An answer that was not offered counts once.
  void remember(
    CallNeedsApproval request,
    ApprovalChoice choice, {
    required Tool tool,
    required String agentId,
    required String? sessionId,
  }) {
    final scope = request.action.scope;
    if (scope == null || !request.choices.contains(choice)) return;
    switch (choice) {
      case ApprovalChoice.session:
        _states.of(sessionId).grant(tool.name, scope);
      case ApprovalChoice.always:
        _kernel.store.rules.add(
          ApprovalRule(
            id: newUuidHex(),
            agentId: agentId,
            toolName: tool.name,
            scope: scope,
            label: request.action.scopeLabel ?? tool.name,
            createdAt: _kernel.now,
          ),
        );
        _kernel.changed(Catalog.tools, agentId: agentId);
      case ApprovalChoice.once || ApprovalChoice.deny:
    }
  }

  String? _excluded(
    Tool tool,
    AgentProfile agent,
    Principal by,
    Origin origin, {
    required String? sessionId,
  }) {
    final descriptor = tool.descriptor;
    if (agent.disabledToolsets.contains(descriptor.toolset)) {
      return 'The user turned the ${descriptor.toolset} tools off.';
    }
    final surfaces = descriptor.surfaces;
    if (surfaces != null &&
        !(surfaces.contains(by.surface) && surfaces.contains(origin.surface))) {
      return _notFromHere(tool.name, origin.surface);
    }
    if (tool is OwnerOnly &&
        !origin.isOwner &&
        origin.surface != Surface.scheduled) {
      return _notFromHere(tool.name, origin.surface);
    }
    if (origin.surface == Surface.group && !groupTools.contains(tool.name)) {
      return _notFromHere(tool.name, origin.surface);
    }
    for (final id in {?sessionId, ?origin.sessionId}) {
      if (!_isNamed(tool, toolsetsOf(_kernel, id))) {
        return 'This conversation was set up without ${tool.name}.';
      }
    }
    return null;
  }

  /// Whether [toolsets], if there are any, include the tool. The tools that
  /// find others are always there; they only show what is allowed.
  static bool _isNamed(Tool tool, Set<String>? toolsets) {
    final toolset = tool.descriptor.toolset;
    return toolsets == null ||
        toolset == 'discovery' ||
        toolsets.contains(toolset);
  }

  static String _notFromHere(String tool, Surface surface) =>
      '$tool is not available ${switch (surface) {
        Surface.group => 'in group conversations',
        Surface.peer => 'to other agents',
        Surface.scheduled => 'in routines',
        Surface.subagent => 'to subagents',
        Surface.directMessage || Surface.app || Surface.client => 'in this conversation',
      }}.';

  bool _isDeniedCommand(String command) {
    final setting = _kernel.config.value('approvals.deny');
    if (setting == null) return false;
    // A setting that is not a list was meant to deny something.
    if (setting is! List<Object?>) return true;
    final patterns = [for (final item in setting) Glob('$item'.trim())];
    if (patterns.isEmpty) return false;
    final texts = {command.trim(), ...simpleCommandsOf(command)};
    return patterns.any((pattern) => texts.any(pattern.matches));
  }

  /// Whether text of a stranger can be behind this call: from this turn, from
  /// a subagent, whose report may repeat what it read, or from the turn that
  /// wrote the task of this subagent.
  bool _isUntrusted(ToolContext context, Origin origin) {
    final sessionId = context.sessionId;
    if (_states.isUntrusted(sessionId, context.turnId)) return true;
    if (sessionId == null) return false;
    final parentId = origin.sessionId;
    return (parentId != null &&
            parentId != sessionId &&
            _states.sawUntrustedText(parentId)) ||
        _kernel.subagents
            .of(sessionId)
            .any((child) => _states.sawUntrustedText(child.sessionId));
  }

  /// For people who are not the owner, reading from an account of the owner is
  /// reading something private. A routine works for the owner.
  static ToolRisk _riskFor(Origin origin, Tool tool, ToolRisk risk) =>
      risk == ToolRisk.read &&
          tool is UsesOwnerAccount &&
          !origin.isOwner &&
          origin.surface != Surface.scheduled
      ? ToolRisk.readPrivate
      : risk;

  bool _hasStoredRule(String agentId, String tool) => _kernel.store.rules
      .all(agentId: agentId)
      .any((rule) => rule.toolName == tool);

  /// Whether the user named the toolset when setting up this routine.
  bool _isNamedForRoutine(Tool tool, Origin origin) =>
      origin.surface == Surface.scheduled &&
      (toolsetsOf(
            _kernel,
            origin.sessionId,
          )?.contains(tool.descriptor.toolset) ??
          false);

  static ToolActionSummary _describe(
    Tool tool,
    JsonMap arguments,
    List<CommandFinding> findings, {
    required bool isUntrusted,
  }) {
    final own = tool.describe(arguments);
    final labels = [for (final finding in findings) finding.label]
        .join(', and ');
    final explanation = findings.isEmpty
        ? own.explanation
        : 'This command $labels.';
    final scopeLabel = own.scopeLabel;
    return ToolActionSummary(
      action: withVisibleControls(own.action),
      explanation: isUntrusted
          ? '$explanation Text from a stranger entered this turn, so this is '
                'asked again.'
          : explanation,
      scope: findings.isEmpty
          ? own.scope
          : ([for (final finding in findings) finding.id]..sort()).join('+'),
      scopeLabel: findings.isEmpty
          ? (scopeLabel == null ? null : withVisibleControls(scopeLabel))
          : 'any command that $labels',
    );
  }
}
