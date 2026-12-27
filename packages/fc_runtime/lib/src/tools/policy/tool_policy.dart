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
import 'call_decision.dart';
import 'command_finding.dart';
import 'command_guard.dart';
import 'glob.dart';
import 'session_state.dart';
import 'shown_action.dart';
import 'surface_policy.dart';
import 'surface_resolver.dart';
import 'tool_rules.dart';

/// Decides whether a call may run. The order is that of
/// `docs/architecture/security.md`: a refusal can come from any step, a
/// permission only from the end.
final class ToolPolicy {
  ToolPolicy(this._kernel, this._states);

  final Kernel _kernel;
  final ToolSessionStates _states;

  ToolRules get _rules =>
      ToolRules.parse(_kernel.config.value('approvals.tools'));

  /// Whether to show [tool] to the model when [by] asks. Tools that would always
  /// be refused are not shown, except private ones that the user can still allow
  /// for a routine. [toolsets] are those named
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
    final job = _routineOf(origin);
    if (!_isNamed(tool, toolsets) && !_isAllowedIn(job, agent.id, tool)) {
      return false;
    }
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
        // Something private is there although the routine may not read it yet:
        // from a call that was refused the user learns that it is wanted, and
        // where to allow it.
        return job != null && risk == ToolRisk.readPrivate ||
            rules.mayAllow(descriptor) ||
            _hasStoredRule(agent.id, tool.name) ||
            _isAllowedIn(job, agent.id, tool) ||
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

  /// Whether a permission for a routine could ever let [tool] run there.
  bool canAllowInRoutines(Tool tool, AgentProfile agent) {
    final descriptor = tool.descriptor;
    final risk = tool is HasVariableRisk
        ? (tool as HasVariableRisk).lowestRisk
        : descriptor.risk;
    return !agent.disabledToolsets.contains(descriptor.toolset) &&
        (descriptor.surfaces?.contains(Surface.scheduled) ?? true) &&
        _rules.effectOn(descriptor) != RuleEffect.deny &&
        policyOf(Surface.scheduled, risk) != PolicyAnswer.deny;
  }

  /// Decides about a call. After a [CallNeedsLookUp] it is asked again, with
  /// what was found in [described].
  PolicyDecision decide(
    Tool tool,
    JsonMap arguments,
    ToolContext context, {
    required AgentProfile agent,
    ToolActionSummary? described,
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
    // What stays is followed for longer than a turn, so who wrote it is asked
    // of the whole conversation.
    final strangerWouldStay = switch (origin) {
      Origin(surface: Surface.directMessage, isOwner: false) =>
        FreshReason.otherPersonWouldStay,
      _ when isUntrusted || _hasTextOfStrangers(context) =>
        FreshReason.strangerWouldStay,
      _ => null,
    };
    findings = [
      for (final finding in findings)
        if (finding.staysForever
            ? strangerWouldStay != null
            : isUntrusted || !finding.onlyAfterUntrusted)
          finding,
    ];

    final risk = _riskFor(origin, tool, tool.riskOf(arguments));
    final table = policyOf(origin.surface, risk);
    if (table == PolicyAnswer.deny) {
      return CallRefused(_notFromHere(tool.name, origin.surface));
    }
    final say = _kernel.say;
    final own = tool.describe(arguments, say);
    final action = shownAction(described ?? own, findings, say);
    final canLookUp = described == null && tool is LooksUpCalls;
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
    final isAllowedInRoutine =
        risk != ToolRisk.spend &&
        rule != RuleEffect.ask &&
        switch (_routineOf(origin)) {
          final jobId? => _kernel.store.rules.allows(
            agentId: agent.id,
            toolName: tool.name,
            scope: null,
            jobId: jobId,
            now: _kernel.now,
          ),
          null => false,
        };
    final isUserRule =
        rule == RuleEffect.allow &&
        risk != ToolRisk.spend &&
        (origin.isOwner || origin.surface == Surface.scheduled);

    if (table == PolicyAnswer.onlyIfAllowed &&
        !hasStoredAnswer &&
        !isUserRule &&
        !isAllowedInRoutine &&
        !_isNamedForRoutine(tool, origin)) {
      if (canLookUp &&
          (tool as LooksUpCalls).looksUpScope &&
          risk != ToolRisk.spend &&
          rule != RuleEffect.ask &&
          _hasStoredRule(agent.id, tool.name)) {
        return const CallNeedsLookUp();
      }
      return CallRefused(
        'Nobody is here to allow ${tool.name}. The user can allow it for this '
        'routine in its settings.',
      );
    }

    final isNamedStanding = findings.any((finding) => finding.staysForever);
    final writesStanding =
        isNamedStanding ||
        tool is WritesStandingText &&
            (tool as WritesStandingText).writesStandingText(arguments, context);
    final freshReason =
        (writesStanding ? strangerWouldStay : null) ??
        (isUntrusted &&
                (isSensitiveAfterUntrusted(risk) ||
                    findings.any((finding) => finding.onlyAfterUntrusted))
            ? FreshReason.strangerInTurn
            : null);
    final needsFreshAnswer = freshReason != null;
    final asks =
        table == PolicyAnswer.ask ||
        rule == RuleEffect.ask ||
        findings.isNotEmpty;
    final mayUseMode =
        origin.isOwner && risk != ToolRisk.spend && rule != RuleEffect.ask;
    final neverAsks = mayUseMode && agent.approvalMode == ApprovalMode.off;
    final keepsInstructions =
        tool is RunsShellCommands &&
        strangerWouldStay != null &&
        !isNamedStanding &&
        !neverAsks;
    if (!needsFreshAnswer &&
            (!asks ||
                hasStoredAnswer ||
                // It names the tool, not a dangerous command.
                (isAllowedInRoutine && findings.isEmpty) ||
                (isUserRule && rule != RuleEffect.ask)) ||
        neverAsks) {
      return CallAllowed(risk, keepsInstructions: keepsInstructions);
    }

    if (canLookUp) return const CallNeedsLookUp();

    return CallNeedsApproval(
      risk: risk,
      keepsInstructions: keepsInstructions,
      action: needsFreshAnswer
          ? shownAction(described ?? own, findings, say, reason: freshReason)
          : action,
      plainAction: withVisibleControls(
        tool.describe(arguments, const Phrases()).action,
      ),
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
    if (tool.isForOwnerOnly &&
        !origin.isOwner &&
        origin.surface != Surface.scheduled) {
      return _notFromHere(tool.name, origin.surface);
    }
    if (origin.surface == Surface.group && !groupTools.contains(tool.name)) {
      return _notFromHere(tool.name, origin.surface);
    }
    for (final id in {?sessionId, ?origin.sessionId}) {
      if (!_isNamed(tool, toolsetsOf(_kernel, id)) &&
          !_isAllowedIn(_routineOf(origin), agent.id, tool)) {
        return 'This conversation was set up without ${tool.name}.';
      }
    }
    return null;
  }

  /// Whether [toolsets], unless they are null, include the tool. The tools that
  /// find others come with any toolset; they only show what is allowed.
  static bool _isNamed(Tool tool, Set<String>? toolsets) {
    final toolset = tool.descriptor.toolset;
    return toolsets == null ||
        toolsets.contains(toolset) ||
        (toolset == 'discovery' && toolsets.isNotEmpty);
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

  /// Whether text of a stranger can be behind this call: from a group, from
  /// this turn, from a subagent, whose report may repeat what it read, or from
  /// the turn that wrote the task of this subagent.
  bool _isUntrusted(ToolContext context, Origin origin) {
    final sessionId = context.sessionId;
    // Anybody can write in a group.
    if (origin.surface == Surface.group) return true;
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

  /// Whether text of a stranger is in what the model sees at all, also from an
  /// earlier turn.
  bool _hasTextOfStrangers(ToolContext context) => switch (context.sessionId) {
    final id? => _states.sawUntrustedText(id),
    null => false,
  };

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
      .any((rule) => rule.toolName == tool && rule.routineId == null);

  /// The routine behind a request, if there is one.
  String? _routineOf(Origin origin) => switch (origin) {
    Origin(surface: Surface.scheduled, :final sessionId?) =>
      _kernel.store.cron.jobOf(sessionId),
    _ => null,
  };

  bool _isAllowedIn(String? jobId, String agentId, Tool tool) =>
      jobId != null &&
      _kernel.store.rules
          .all(agentId: agentId)
          .any(
            (rule) =>
                rule.routineId == jobId &&
                rule.toolName == tool.name &&
                rule.scope == routineScopeOf(tool),
          );

  /// What a permission for a routine covers: everything the tool does, as long
  /// as it stays the same tool.
  static String routineScopeOf(Tool tool) => tool is HasChangingDefinition
      ? (tool as HasChangingDefinition).definitionScope
      : '';

  /// Whether the user named the toolset when setting up this routine.
  bool _isNamedForRoutine(Tool tool, Origin origin) =>
      origin.surface == Surface.scheduled &&
      (toolsetsOf(
            _kernel,
            origin.sessionId,
          )?.contains(tool.descriptor.toolset) ??
          false);
}
