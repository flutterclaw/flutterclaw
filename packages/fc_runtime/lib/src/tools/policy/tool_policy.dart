import 'package:fc_core/fc_core.dart';

import '../../api/agent.dart';
import '../../api/catalog.dart';
import '../../api/event.dart';
import '../../api/interaction.dart';
import '../../api/principal.dart';
import '../../api/tool.dart';
import '../../engine/system_prompt.dart' show isGroupChat, isWithStranger;
import '../../kernel/kernel.dart';
import '../addresses/given_addresses.dart';
import '../addresses/own_requests.dart';
import '../pipeline/shown_text.dart';
import '../tool_traits.dart';
import 'argument_names.dart';
import 'call_decision.dart';
import 'command_finding.dart';
import 'command_floor.dart';
import 'delegation.dart';
import 'named_tools.dart';
import 'own_request_rule.dart';
import 'routine_recipients.dart';
import 'session_state.dart';
import 'shown_action.dart';
import 'stranger_text.dart';
import 'surface_policy.dart';
import 'surface_resolver.dart';
import 'tool_rules.dart';

/// Decides whether a call may run. The order is that of
/// `docs/architecture/security.md`: a refusal can come from any step, a
/// permission only from the end.
final class ToolPolicy {
  ToolPolicy(this._kernel, this._states, this._given)
    : _strangers = StrangerText(_kernel, _states),
      _ownRequests = OwnRequestRule(
        _kernel,
        _states,
        StrangerText(_kernel, _states),
        _given,
      );

  final Kernel _kernel;
  final GivenAddresses _given;
  final ToolSessionStates _states;
  final StrangerText _strangers;
  final OwnRequestRule _ownRequests;

  late final NamedTools _named = NamedTools(_kernel);

  ToolRules get _rules =>
      ToolRules.parse(_kernel.config.value('approvals.tools'));

  /// What the rules for all agents say about every call of [tool].
  RuleEffect? ruleFor(Tool tool) => _rules.effectOn(tool.descriptor);

  /// Whether to show [tool] to the model when [by] asks. Tools that would always
  /// be refused are not shown, except private ones that the user can still allow
  /// for a routine. [toolsets] are those named
  /// for a job, which allows them.
  bool mayOffer(
    Tool tool,
    AgentProfile own,
    Principal by, {
    String? sessionId,
    Set<String>? toolsets,
  }) {
    final agent = boundBy(
      own,
      delegatorsOf(_kernel, sessionId ?? by.subagentSessionId),
    );
    final descriptor = tool.descriptor;
    final origin = originOf(_kernel, by, sessionId);
    if (_excluded(tool, agent, by, origin, sessionId: sessionId) != null) {
      return false;
    }
    final job = _routineOf(origin);
    if (!_isNamed(tool, toolsets) && !_isAllowedIn(job, tool)) {
      return false;
    }
    final rules = _rules;
    final rule = rules.effectOn(descriptor);
    if (rule == RuleEffect.deny ||
        rule == RuleEffect.ask && !_kernel.interactions.canAsk(by)) {
      return false;
    }
    if (origin.surface == Surface.scheduled && tool.namingAction != null) {
      return _hasNames(tool, agent.id, job);
    }
    final risk = _riskFor(
      origin,
      tool,
      tool is HasVariableRisk
          ? (tool as HasVariableRisk).lowestRisk
          : descriptor.risk,
    );
    switch (_answerFor(origin, tool, risk)) {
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
            _isAllowedIn(job, tool) ||
            job == null &&
                toolsets != null &&
                NamedTools.isNamedIn(toolsets, tool) ||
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
    return !agent.disabledToolsets.contains(tool.descriptor.toolset) &&
        // Nobody can be asked there, so "ask" means no.
        const {null, RuleEffect.allow}.contains(ruleFor(tool)) &&
        reachesRoutines(tool);
  }

  /// Whether there is anything at all a routine may do with [tool].
  static bool reachesRoutines(Tool tool) {
    final descriptor = tool.descriptor;
    final risk = tool is HasVariableRisk
        ? (tool as HasVariableRisk).lowestRisk
        : descriptor.risk;
    return (descriptor.surfaces?.contains(Surface.scheduled) ?? true) &&
        _answerFor(
              const Origin(Surface.scheduled, isOwner: false),
              tool,
              risk,
            ) !=
            PolicyAnswer.deny;
  }

  /// The table, and what differs from it where the user allows things by name: a
  /// routine may use what was named beforehand, or what a server does that the
  /// user has added, also when that destroys something. The owner is asked about
  /// money in their own chat as well as in the app, and nobody else can spend it.
  static PolicyAnswer _answerFor(Origin origin, Tool tool, ToolRisk risk) =>
      switch ((origin.surface, risk)) {
        (Surface.scheduled, ToolRisk.control)
            when tool.namingAction != null || tool is HasChangingDefinition =>
          PolicyAnswer.onlyIfAllowed,
        (Surface.directMessage, ToolRisk.spend) when origin.isOwner =>
          PolicyAnswer.ask,
        _ => policyOf(origin.surface, risk),
      };

  /// Whether the user has named anything [tool] may use in the routine [jobId].
  bool _hasNames(Tool tool, String agentId, String? jobId) =>
      _kernel.store.rules.all().any(
        (rule) =>
            rule.toolName == tool.name &&
            rule.scope.startsWith('${tool.namingAction} ') &&
            (rule.routineId == null
                ? rule.agentId == agentId
                : rule.routineId == jobId),
      );

  /// [permission], which is about [tool], with what keeps it from having an effect.
  ApprovalRule tell(ApprovalRule permission, Tool tool, AgentProfile agent) =>
      permission.told(
        ruleForAll: ruleFor(tool),
        gap: agent.disabledToolsets.contains(tool.descriptor.toolset)
            ? PermissionGap.toolsOff
            : tool is HasChangingDefinition &&
                  permission.scope !=
                      (tool as HasChangingDefinition).definitionScope
            ? PermissionGap.toolChanged
            : null,
        reachesRoutines: reachesRoutines(tool),
      );

  /// Decides about a call. After a [CallNeedsLookUp] it is asked again, with
  /// what was found in [described].
  PolicyDecision decide(
    Tool tool,
    JsonMap arguments,
    ToolContext context, {
    required AgentProfile agent,
    ToolActionSummary? described,
  }) {
    final others = delegatorsOf(_kernel, context.sessionId);
    return _decide(
      tool,
      arguments,
      context,
      agent: boundBy(agent, others),
      delegators: [for (final other in others) other.id],
      described: described,
    );
  }

  /// Whether what a call sends can go out before anybody has answered: nothing in
  /// it can be there because a stranger wanted it.
  bool mayLookAt(Tool tool, JsonMap arguments, ToolContext context) =>
      _ownRequests
          .of(
            tool,
            arguments,
            context,
            origin: originOf(_kernel, context.principal, context.sessionId),
          )
          .isEmpty;

  PolicyDecision _decide(
    Tool tool,
    JsonMap arguments,
    ToolContext context, {
    required AgentProfile agent,
    required List<String> delegators,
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
    if (tool.isSetUpFirst &&
        _states.of(context.sessionId).isRefusedIn(context.turnId, tool.name)) {
      return CallRefused(
        'The user did not want ${tool.name} to be set up now. Go on without it.',
      );
    }

    final rules = _rules;
    final names = argumentNames(tool, arguments, context);
    final rule = rules.effectOn(tool.descriptor, arguments, names);
    if (rule == RuleEffect.deny) {
      return CallRefused('The user does not allow ${tool.name}.');
    }

    // The floor holds in every mode and for everybody, so it comes before
    // anything that could allow the call.
    final floor = commandFloor(_kernel, tool, arguments);
    if (floor.refusal case final refusal?) return CallRefused(refusal);

    final state = _states.of(context.sessionId);
    final isUntrusted = _strangers.isBehind(context, origin);
    final seesStrangers = isUntrusted || _strangers.isSeen(context);
    // What stays is followed for longer than a turn, so who wrote it is asked
    // of the whole conversation.
    final strangerWouldStay = switch (origin) {
      Origin(surface: Surface.directMessage, isOwner: false) =>
        FreshReason.otherPersonWouldStay,
      _ when seesStrangers => FreshReason.strangerWouldStay,
      _ => null,
    };
    // Every address is a way out for what the agent knows.
    final sent = _ownRequests.of(
      tool,
      arguments,
      context,
      origin: origin,
      openSite: described?.facts.site,
    );
    final unasked = rules.allowsAddresses(tool.descriptor, arguments, names)
        ? const <OwnRequest>[]
        : [
            for (final request in sent)
              if (!request.isAllowed) request,
          ];
    final findings = [
      for (final finding in floor.findings)
        if (finding.staysForever
            ? strangerWouldStay != null
            : seesStrangers || !finding.onlyAfterUntrusted)
          finding,
      if (unasked.isNotEmpty && tool is RunsShellCommands)
        CommandFinding.newAddress,
    ];

    final risk = _riskFor(origin, tool, tool.riskIn(arguments, context));
    final table = _answerFor(origin, tool, risk);
    if (table == PolicyAnswer.deny) {
      return CallRefused(_notFromHere(tool.name, origin.surface));
    }
    final say = _kernel.say;
    final own = tool.describe(arguments, say);
    final action = shownAction(
      described ?? own,
      findings,
      say,
      devices: floor.devices,
    );
    final canLookUp = described == null && tool is LooksUpCalls;
    final needsOwner = action.isDecidedOnPhone;
    final routineId = _routineOf(origin);
    // A routine keeps to what was named, so nothing else counts for it.
    final isByName =
        tool.namingAction != null && origin.surface == Surface.scheduled;
    bool isNamedIn(String scope) =>
        routineId != null &&
        _namesFor(scope).any(
          (name) => _kernel.store.rules.allows(
            agentId: agent.id,
            toolName: tool.name,
            scope: name,
            jobId: routineId,
            now: _kernel.now,
          ),
        );
    bool isKept(String scope) =>
        isByName && isNamedIn(scope) ||
        state.isGranted(tool.name, scope) ||
        state.isGrantedFor(context.turnId, tool.name, scope) ||
        ((origin.isOwner || origin.surface == Surface.scheduled) &&
            // What was allowed one agent for good is not allowed another one
            // that borrows it.
            [agent.id, ...delegators].every(
              (id) => _kernel.store.rules.allows(
                agentId: id,
                toolName: tool.name,
                scope: scope,
                now: _kernel.now,
              ),
            ));
    final kept = action.kept.keys;
    final hasStoredAnswer =
        risk != ToolRisk.spend &&
        rule != RuleEffect.ask &&
        kept.isNotEmpty &&
        kept.every(isKept);
    final keepsAnswer =
        tool is KeepsAnswers &&
        (tool as KeepsAnswers).keepsAnswerAfterStrangers(arguments);
    // The user has allowed what the agent uses, with all that others write there.
    final standsAfterStrangers =
        risk != ToolRisk.spend &&
        (action.grants.isNotEmpty ||
            action.standsAfterStrangers ||
            keepsAnswer);
    final isAllowedInRoutine =
        risk != ToolRisk.spend &&
        rule != RuleEffect.ask &&
        !isByName &&
        switch (routineId) {
          final jobId? => _kernel.store.rules.allowsInRoutine(
            toolName: tool.name,
            jobId: jobId,
            scope: routineScopeOf(tool),
            now: _kernel.now,
          ),
          null => false,
        };
    final isUserRule =
        rule == RuleEffect.allow &&
        risk != ToolRisk.spend &&
        !isByName &&
        (origin.isOwner || origin.surface == Surface.scheduled);

    if (table == PolicyAnswer.onlyIfAllowed &&
        !hasStoredAnswer &&
        !isUserRule &&
        !isAllowedInRoutine &&
        (isByName || !_isNamedForRoutine(tool, origin))) {
      if (canLookUp &&
          (tool as LooksUpCalls).looksUpScope &&
          risk != ToolRisk.spend &&
          rule != RuleEffect.ask &&
          (_hasStoredRule(agent.id, tool.name) ||
              isByName && _hasNames(tool, agent.id, routineId))) {
        return const CallNeedsLookUp();
      }
      return CallRefused(
        RoutineRecipients.notAllowed(tool.name),
        missing: tool.name,
      );
    }

    final isForRoutine = isAllowedInRoutine || _isNamedForRoutine(tool, origin);
    final obstacle =
        isUntrusted && isForRoutine && isSensitiveAfterUntrusted(risk)
        ? _obstacleInRoutine(tool, arguments, context, origin)
        : null;
    // Naming the tools of a server says nothing about what they have become.
    final isChanged = tool is HasChangingDefinition && !isAllowedInRoutine;
    final holdsInRoutine =
        isForRoutine &&
        (keepsAnswer || _isForRoutines(tool) && obstacle == null && !isChanged);

    final isNamedStanding = findings.any((finding) => finding.staysForever);
    final writesStanding =
        isNamedStanding ||
        tool is WritesStandingText &&
            (tool as WritesStandingText).writesStandingText(
              arguments,
              context,
            ) &&
            !(origin.surface == Surface.scheduled &&
                tool is TicksOffTasks &&
                (tool as TicksOffTasks).onlyTicksOff(arguments, context));
    final sendsData = findings.any(
      (finding) =>
          finding.onlyAfterUntrusted && finding != CommandFinding.newAddress,
    );
    final freshReason =
        (writesStanding ? strangerWouldStay : null) ??
        (isUntrusted &&
                (isSensitiveAfterUntrusted(risk) || sendsData) &&
                !(standsAfterStrangers && hasStoredAnswer || holdsInRoutine)
            ? FreshReason.strangerInTurn
            : null) ??
        (sendsData ? FreshReason.strangerInChat : null) ??
        (unasked.isNotEmpty ? FreshReason.ownRequest : null);
    final needsFreshAnswer = freshReason != null;
    final asks =
        table == PolicyAnswer.ask ||
        rule == RuleEffect.ask ||
        needsOwner ||
        findings.isNotEmpty;
    final needsConsent =
        needsOwner ||
        tool.isSetUpFirst ||
        tool is NeedsConsent && (tool as NeedsConsent).needsConsent(arguments);
    final mayUseMode =
        origin.isOwner &&
        risk != ToolRisk.spend &&
        rule != RuleEffect.ask &&
        !needsConsent;
    final neverAsks = mayUseMode && agent.approvalMode == ApprovalMode.off;
    // The card names every other site it could be sent on to.
    final keepsToSite =
        sent.isNotEmpty && sent.every((request) => request.beyond == null);
    final keepsInstructions =
        tool is RunsShellCommands &&
        strangerWouldStay != null &&
        !isNamedStanding &&
        !neverAsks;
    if (!needsFreshAnswer &&
            (!asks ||
                hasStoredAnswer ||
                // It names the tool, not a dangerous command.
                (isAllowedInRoutine && findings.isEmpty && !needsOwner) ||
                (isUserRule && rule != RuleEffect.ask && !needsConsent)) ||
        neverAsks) {
      if (canLookUp &&
          tool is MayBeDecidedOnPhone &&
          (tool as MayBeDecidedOnPhone).mayBeDecidedOnPhone(arguments)) {
        return const CallNeedsLookUp();
      }
      return CallAllowed(
        risk,
        keepsInstructions: keepsInstructions,
        keepsToSite: keepsToSite && !neverAsks,
      );
    }

    if (canLookUp) return const CallNeedsLookUp();

    // Whether nothing but the address is new about the call.
    final isAboutAddress =
        freshReason == FreshReason.ownRequest &&
        findings.every((finding) => finding == CommandFinding.newAddress) &&
        (findings.isNotEmpty || table == PolicyAnswer.allow);
    if (freshReason == FreshReason.ownRequest &&
        !_kernel.interactions.canAsk(by)) {
      return CallRefused(OwnRequestRule.refusalOf(unasked));
    }
    if (freshReason == FreshReason.strangerWouldStay &&
        origin.surface == Surface.scheduled &&
        !_kernel.interactions.canAsk(by)) {
      return const CallRefused(standingTextInRoutine);
    }
    if (freshReason == FreshReason.strangerInTurn &&
        routineId != null &&
        !_kernel.interactions.canAsk(by)) {
      return CallRefused(
        isChanged && !isUserRule
            ? RoutineRecipients.notAllowed(tool.name, isChanged: true)
            : RoutineRecipients.refusalOf(
                tool.name,
                obstacle?.words,
                site: obstacle?.site,
              ),
      );
    }
    final shown = switch (freshReason) {
      null => action,
      _ when isAboutAddress => shownRequests(
        findings.isEmpty ? null : action,
        unasked,
        say,
      ),
      _ => shownAction(
        described ?? own,
        findings,
        say,
        reason: freshReason,
        devices: floor.devices,
      ),
    };
    final ruleName = isAboutAddress ? siteRuleName : tool.name;
    final mayBeKept =
        shown.kept.isNotEmpty &&
        risk != ToolRisk.spend &&
        rule != RuleEffect.ask &&
        (!needsFreshAnswer ||
            standsAfterStrangers ||
            freshReason == FreshReason.ownRequest &&
                OwnRequestRule.settles(ruleName, shown.scope, unasked));
    return CallNeedsApproval(
      risk: risk,
      keepsInstructions: keepsInstructions,
      keepsToSite: keepsToSite,
      ruleName: ruleName,
      action: shown,
      plainAction: withVisibleControls(
        tool.describe(arguments, const Phrases()).action,
      ),
      choices: [
        ApprovalChoice.once,
        if (mayBeKept) ...[
          ApprovalChoice.session,
          // It would be kept for one of the agents and have no effect.
          if (origin.isOwner && delegators.isEmpty) ApprovalChoice.always,
        ],
        ApprovalChoice.deny,
      ],
      mayBeReviewed:
          mayUseMode &&
          !needsFreshAnswer &&
          agent.approvalMode == ApprovalMode.smart,
    );
  }

  /// Remembers an answer. An answer that was not offered counts once, which for
  /// what the agent uses until it is done means until the turn ends.
  void remember(
    CallNeedsApproval request,
    ApprovalChoice choice, {
    required Tool tool,
    required String agentId,
    required String? sessionId,
    required String? turnId,
  }) {
    final action = request.action;
    final state = _states.of(sessionId);
    if (choice != ApprovalChoice.deny && request.risk != ToolRisk.spend) {
      for (final scope in action.grants.keys) {
        state.grantFor(turnId, request.ruleName, scope);
      }
    }
    if (!request.choices.contains(choice)) return;
    switch (choice) {
      case ApprovalChoice.session:
        for (final scope in action.kept.keys) {
          state.grant(request.ruleName, scope);
        }
      case ApprovalChoice.always:
        for (final MapEntry(key: scope, value: label) in action.kept.entries) {
          _kernel.store.rules.add(
            ApprovalRule(
              id: newUuidHex(),
              agentId: agentId,
              toolName: request.ruleName,
              scope: scope,
              label: label.isEmpty ? tool.name : label,
              createdAt: _kernel.now,
            ),
          );
        }
        if (action.kept.isNotEmpty) {
          _kernel.changed(Catalog.tools, agentId: agentId);
        }
      case ApprovalChoice.once || ApprovalChoice.deny:
    }
  }

  /// The user did not allow [tool] in this turn. Only what has to be set up is
  /// not asked about again: the model may have another command in mind.
  void refused(Tool tool, {required String? sessionId, String? turnId}) {
    if (tool.isSetUpFirst) _states.of(sessionId).refuseIn(turnId, tool.name);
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
        !(surfaces.contains(by.rulesOf) && surfaces.contains(origin.surface))) {
      return _notFromHere(tool.name, origin.surface);
    }
    if (tool.isSetUpFirst && !origin.isOwner) {
      return '${tool.name} has to be set up first, which only the owner can '
          'start, in the app or in their own chat with you.';
    }
    if (tool.isForOwnerOnly &&
        !origin.isOwner &&
        origin.surface != Surface.scheduled) {
      return origin.surface == Surface.directMessage ||
              _isWithStranger(sessionId)
          ? _onlyForOwner(tool.name)
          : _notFromHere(tool.name, origin.surface);
    }
    // A group stays a group whoever continues it from elsewhere. Only a message
    // that the owner's own account wrote there gets their tools.
    final isInGroup =
        !origin.isOwnerInGroup &&
        (origin.surface == Surface.group ||
            {?sessionId, ?origin.sessionId}.any(_isGroupChat));
    if (isInGroup && !groupTools.contains(tool.name)) {
      return _isWithStranger(sessionId)
          ? _onlyForOwner(tool.name)
          : _notFromHere(tool.name, Surface.group);
    }
    for (final id in {?sessionId, ?origin.sessionId}) {
      if (!_isNamed(tool, toolsetsOf(_kernel, id)) &&
          !_isAllowedIn(_routineOf(origin), tool)) {
        return 'This conversation was set up without ${tool.name}.';
      }
    }
    return null;
  }

  bool _isGroupChat(String sessionId) =>
      switch (_kernel.store.sessions.find(sessionId)) {
        final session? => isGroupChat(session),
        null => false,
      };

  bool _isWithStranger(String? sessionId) => switch (sessionId == null
      ? null
      : _kernel.store.sessions.find(sessionId)) {
    final session? => isWithStranger(session),
    null => false,
  };

  /// Whether [toolsets], unless they are null, include the tool. The tools that
  /// find others come with any toolset; they only show what is allowed.
  static bool _isNamed(Tool tool, Set<String>? toolsets) {
    final toolset = tool.descriptor.toolset;
    return toolsets == null ||
        toolsets.contains(everyToolset) ||
        NamedTools.isNamedIn(toolsets, tool) ||
        (toolset == 'discovery' && toolsets.isNotEmpty);
  }

  /// The names that cover [scope]: itself, and what it is in. Whoever lets a
  /// routine send with an app lets it send to everybody there.
  static Iterable<String> _namesFor(String scope) => {
    scope,
    scope.split(' ').take(2).join(' '),
  };

  /// The instructions of such a chat say what there is to do about it.
  static String _onlyForOwner(String tool) =>
      '$tool works only for your owner, and the account that writes here is not '
      'known as theirs. Say so, with what your instructions tell you about whom '
      'you are talking with. Do not look for a way around it.';

  static String _notFromHere(String tool, Surface surface) =>
      '$tool is not available ${switch (surface) {
        Surface.group => 'in group conversations',
        Surface.peer => 'to other agents',
        Surface.scheduled => 'in routines',
        Surface.subagent => 'to subagents',
        Surface.directMessage || Surface.app || Surface.client => 'in this conversation',
      }}.';

  /// For people who are not the owner, reading from an account of the owner is
  /// reading something private. A routine works for the owner. Setting something
  /// up changes the phone.
  static ToolRisk _riskFor(Origin origin, Tool tool, ToolRisk risk) =>
      tool.isSetUpFirst
      ? ToolRisk.control
      : risk == ToolRisk.read &&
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

  /// Whether the user has let the routine [jobId] use [tool]. That holds for the
  /// whole routine, so also for another agent that helps it.
  bool _isAllowedIn(String? jobId, Tool tool) =>
      jobId != null &&
      _kernel.store.rules.all().any(
        (rule) =>
            rule.routineId == jobId &&
            rule.toolName == tool.name &&
            (tool.namingAction != null || rule.scope == routineScopeOf(tool)),
      );

  /// What a permission for a routine covers: everything the tool does, as long
  /// as it stays the same tool.
  static String routineScopeOf(Tool tool) => tool is HasChangingDefinition
      ? (tool as HasChangingDefinition).definitionScope
      : '';

  /// Whether what a routine may do with [tool] goes on after it has read text of
  /// others: the user knows who gets something, or what the tool does.
  static bool _isForRoutines(Tool tool) =>
      tool is NamesRecipients || tool is HasChangingDefinition;

  /// What keeps a permission of a routine from holding after text of others, if
  /// there is something. Its words are null when nobody could be chosen for the
  /// call. The user can allow its site instead of writing down who is meant.
  ({String? words, String? site})? _obstacleInRoutine(
    Tool tool,
    JsonMap arguments,
    ToolContext context,
    Origin origin,
  ) {
    if (tool is! NamesRecipients) return null;
    final chosen = RoutineRecipients(
      _kernel,
      _given,
      _ownRequests,
      context,
      origin,
    );
    final words = (tool as NamesRecipients).strangeRecipient(arguments, chosen);
    if (words == null) return null;
    if (tool is MayLackRecipient &&
        (tool as MayLackRecipient).lacksRecipient(arguments)) {
      return (words: null, site: null);
    }
    final address = tool is ReachesSites
        ? (tool as ReachesSites).addressOf(arguments)
        : null;
    return (
      words: words,
      site: address == null ? null : chosen.missingSite(address),
    );
  }

  /// Whether the user named the tool or its toolset when setting up this routine,
  /// and has not taken the tool away since.
  bool _isNamedForRoutine(Tool tool, Origin origin) =>
      origin.surface == Surface.scheduled &&
      NamedTools.isNamedIn(
        toolsetsOf(_kernel, origin.sessionId) ?? const {},
        tool,
      ) &&
      switch (_routineOf(origin)) {
        final jobId? => !_named.isTakenAway(jobId, tool.name),
        null => true,
      };
}
