import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart' show ToolCallPart;
import 'package:logging/logging.dart';

import '../api/agent.dart';
import '../api/catalog.dart';
import '../api/cron.dart';
import '../api/event.dart';
import '../api/host.dart';
import '../api/principal.dart';
import '../api/refusal.dart';
import '../api/runtime.dart';
import '../api/tool.dart';
import '../kernel/kernel.dart';
import '../kernel/ports.dart';
import '../kernel/refuse.dart';
import '../mcp/mcp.dart' show McpToolSource;
import 'addresses/given_addresses.dart';
import 'addresses/web_address.dart';
import 'builtin_tools.dart';
import 'call_resolver.dart';
import 'chat_reminder_calls.dart';
import 'discovery/batch_tool.dart';
import 'host_tool.dart';
import 'net/safe_http.dart';
import 'pipeline/parallel.dart';
import 'pipeline/result_shaper.dart';
import 'pipeline/tool_executor.dart';
import 'policy/missing_permissions.dart';
import 'policy/named_tools.dart';
import 'policy/session_state.dart';
import 'policy/tool_policy.dart';
import 'terminal/background_jobs.dart';
import 'terminal/job_watch.dart';
import 'tool_traits.dart';
import 'words_of_user.dart';

final Logger _log = Logger('fc.tools');

/// Every tool there is, and the only way to run one.
///
/// Tools come from the runtime itself, from other parts of the app, from the
/// phone and from MCP servers. When two have the same name, the first of these
/// wins, so nothing from outside can take the place of a built-in tool.
final class LocalTools implements ToolService, ToolBox {
  LocalTools(this._kernel, {this._givenHttp});

  final Kernel _kernel;
  final SafeHttp? _givenHttp;

  late final SafeHttp _http = _givenHttp ?? SafeHttp();
  late final ToolSessionStates _states = ToolSessionStates(_kernel);
  late final ResultShaper _shaper = ResultShaper(_kernel);
  late final GivenAddresses _given = GivenAddresses(_kernel, _toolsFor);
  late final ToolPolicy _policy = ToolPolicy(_kernel, _states, _given);
  late final BackgroundJobs _jobs = BackgroundJobs(_kernel);
  late final JobWatch _watch = JobWatch(_kernel, _jobs);
  late final NamedTools _named = NamedTools(_kernel);
  late final ToolExecutor _executor = ToolExecutor(
    _kernel,
    _states,
    _policy,
    _shaper,
  );
  late final Map<String, Tool> _builtIn = {
    for (final tool in builtInTools(
      _kernel,
      states: _states,
      shaper: _shaper,
      http: _http,
      jobs: _jobs,
      watch: _watch,
      deferred: _deferredFor,
      listed: _listedFor,
      mayLookAt: _policy.mayLookAt,
      toolsOf: (agentId) => _toolsFor(agentId).values,
    ))
      tool.name: tool,
  };
  final Map<String, Tool> _registered = {};
  final Map<String, HostToolAdapter> _hostTools = {};
  StreamSubscription<void>? _hostChanges;
  StreamSubscription<RuntimeEvent>? _turnEnds;

  /// Turns under way that ran a tool of the phone.
  final Set<String> _hostTurns = {};

  /// Calls outside a conversation that are under way.
  final Set<Future<void>> _invocations = {};
  final CancelToken _life = CancelToken();

  /// Tells clients when the tools of the phone change, and the phone when a turn
  /// that used them is over. Everything else works without it.
  void start() {
    _completeRoutines();
    _watch.start();
    _hostChanges ??= _kernel.host.tools.changes.listen((_) {
      _completeRoutines();
      _kernel.toolsChanged();
    });
    _turnEnds ??= _kernel.events.stream.listen((event) {
      if (event is TurnCompleted && _hostTurns.remove(event.turnId)) {
        unawaited(_tellTurnEnded(event.turnId));
      }
    });
  }

  Future<void> _tellTurnEnded(String turnId) async {
    try {
      await _kernel.host.tools.turnEnded(turnId);
    } on Object catch (error, stack) {
      _log.warning('The phone did not note the end of a turn', error, stack);
    }
  }

  /// Stops calls outside a conversation and network requests that are under
  /// way. No tool can run or use the network afterwards.
  Future<void> close() async {
    _life.cancel('The app is closing.');
    await _hostChanges?.cancel();
    _hostChanges = null;
    await _turnEnds?.cancel();
    _turnEnds = null;
    await _watch.close();
    _http.close();
    await Future.wait([..._invocations]);
    final turns = [..._hostTurns];
    _hostTurns.clear();
    await Future.wait(turns.map(_tellTurnEnded));
  }

  /// Deletes stored tool results nobody needs any more. Called by the
  /// housekeeping.
  void cleanUp() => _shaper.spill.cleanUp();

  // Catalog

  /// All tools of an agent by name. A null [agentId] means those of any agent.
  Map<String, Tool> _toolsFor(String? agentId) {
    final tools = <String, Tool>{};
    void add(Iterable<Tool> more) {
      for (final tool in more) {
        tools.putIfAbsent(tool.name, () => tool);
      }
    }

    add(_builtIn.values);
    add(_registered.values);
    add(_kernel.host.tools.tools.map(_adapterOf));
    if (_kernel.mcp case final McpToolSource mcp) {
      final agents = agentId == null
          ? [for (final agent in _kernel.agents.all) agent.id]
          : [agentId];
      for (final id in agents) {
        add(mcp.toolsOf(id));
      }
    }
    return tools;
  }

  HostToolAdapter _adapterOf(HostTool tool) {
    final name = tool.descriptor.name;
    final known = _hostTools[name];
    if (known != null && identical(known.tool, tool)) return known;
    return _hostTools[name] = HostToolAdapter(
      tool,
      _kernel.host.tools,
      http: _http,
      isMetered: () => _kernel.host.status.isMetered,
      words: WordsOfUser(_kernel),
      reminders: ChatReminderCalls(_kernel),
    );
  }

  @override
  List<Toolset> get toolsets {
    final known = {
      for (final toolset in knownToolsets(_kernel.say)) toolset.id: toolset,
    };
    for (final tool in _toolsFor(null).values) {
      final id = tool.descriptor.toolset;
      known.putIfAbsent(
        id,
        () => Toolset(
          id,
          id.startsWith('mcp-')
              ? _kernel.say('Tools of the server “{name}”', {
                  'name': id.substring(4),
                })
              : _kernel.say('Functions of this phone: {name}', {
                  'name': id.replaceAll('_', ' '),
                }),
        ),
      );
    }
    return known.values.toList();
  }

  @override
  List<ToolView> toolsOf(String agentId, {Principal by = Principal.owner}) {
    final agent = _kernel.agents.find(agentId);
    if (agent == null) return const [];
    return [
      for (final tool in _toolsFor(agent.id).values)
        ToolView(
          descriptor: tool.descriptor,
          isEnabled: _policy.mayOffer(tool, agent, by),
          isAvailable: tool.isAvailable(by),
          unavailableReason: tool is ExplainsAbsence
              ? (tool as ExplainsAbsence).absenceReason
              : null,
          rule: _policy.ruleFor(tool),
        ),
    ];
  }

  @override
  void register(Tool tool) {
    final name = tool.name;
    if (!RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(name)) {
      throw ArgumentError.value(name, 'tool', 'Not a valid tool name');
    }
    if (_builtIn.containsKey(name) || _registered.containsKey(name)) {
      throw ArgumentError.value(name, 'tool', 'There is a tool of this name');
    }
    _registered[name] = tool;
    if (_kernel.phase != RuntimePhase.starting) _kernel.toolsChanged();
  }

  @override
  List<ApprovalRule> rules({String? agentId}) {
    final rules = _kernel.store.rules.all(agentId: agentId);
    if (rules.isEmpty) return rules;
    final tools = {
      for (final id in {for (final rule in rules) rule.agentId})
        id: _toolsFor(id),
    };
    return [
      for (final rule in rules)
        switch ((
          tools[rule.agentId]?[rule.toolName],
          _kernel.agents.find(rule.agentId),
        )) {
          (final tool?, final agent?) => _policy.tell(rule, tool, agent),
          _ => rule,
        },
    ];
  }

  @override
  Future<ApprovalRule> allowInRoutine(
    String routineId,
    String toolName, {
    ({String scope, String label})? only,
    Principal by = Principal.owner,
  }) async {
    final job = _kernel.cron.find(routineId);
    if (job == null) throw notFound('id', 'No job "$routineId".');
    final agent = requireAgent(_kernel, job.agentId);
    final tool = _toolsFor(agent.id)[toolName];
    if (tool == null) throw notFound('tool', 'No tool "$toolName".');
    final mayAllow = _kernel.interactions.mayAdminister(by);
    if (!mayAllow ||
        !_policy.canAllowInRoutines(tool, agent) ||
        (only == null) != (tool.namingAction == null)) {
      throw RuntimeRefusal(
        RefusalReason.permissionDenied,
        detail: mayAllow
            ? 'No routine of this agent may use $toolName.'
            : 'Only the owner can give permissions.',
      );
    }
    return _keptFor(
      job,
      ApprovalRule.inRoutine(
        job,
        tool.name,
        scope: only?.scope ?? ToolPolicy.routineScopeOf(tool),
        label: only?.label,
        createdAt: _kernel.now,
      ),
    );
  }

  @override
  Future<ApprovalRule> allowSiteInRoutine(
    String routineId,
    String site, {
    Principal by = Principal.owner,
  }) async {
    final job = _kernel.cron.find(routineId);
    if (job == null) throw notFound('id', 'No job "$routineId".');
    if (!_kernel.interactions.mayAdminister(by)) {
      throw const RuntimeRefusal(
        RefusalReason.permissionDenied,
        detail: 'Only the owner can give permissions.',
      );
    }
    final url = Uri.tryParse('https://$site');
    final host = url == null ? null : WebAddress.of(url)?.site;
    if (host == null || host != site || !_isSite.hasMatch(site)) {
      throw invalid('site', 'This is not the name of a site.');
    }
    return _keptFor(
      job,
      ApprovalRule.forSite(job, host, createdAt: _kernel.now),
    );
  }

  static final RegExp _isSite = RegExp(r'^[a-z0-9_.:\[\]-]+$');

  /// Stores [rule] of [job], unless the same is there.
  ApprovalRule _keptFor(CronJob job, ApprovalRule rule) {
    ApprovalRule? known() => rules(agentId: job.agentId)
        .where(
          (other) =>
              other.routineId == job.id &&
              other.toolName == rule.toolName &&
              other.scope == rule.scope,
        )
        .firstOrNull;
    if (rule.site == null) _named.allowed(job.id, rule.toolName);
    MissingPermissions(_kernel).decided(job.id);
    if (known() case final there?) return there;
    _kernel.store.rules.add(rule);
    _kernel
      ..changed(Catalog.tools, agentId: job.agentId)
      ..changed(Catalog.cron, agentId: job.agentId);
    return known()!;
  }

  @override
  Future<void> removeRule(String id) async {
    final rule = rules().where((rule) => rule.id == id).firstOrNull;
    if (rule == null) return;
    _kernel.store.transaction(() {
      _kernel.store.rules.remove(id);
      if (_isWholeTool(rule)) {
        if (_kernel.cron.find(rule.routineId!) case final job?) {
          _named.takenAway(job, rule.toolName);
        }
      }
    });
    _kernel.changed(Catalog.tools, agentId: rule.agentId);
    if (rule.routineId != null) {
      _kernel.changed(Catalog.cron, agentId: rule.agentId);
    }
  }

  /// Whether [rule] lets a routine use a tool as it is. One that has changed is
  /// off on the page already, so whoever removes it has decided nothing new.
  bool _isWholeTool(ApprovalRule rule) =>
      rule.routineId != null &&
      rule.site == null &&
      rule.gap != PermissionGap.toolChanged &&
      _toolsFor(rule.agentId)[rule.toolName]?.namingAction == null;

  // For the engine

  @override
  void keepNamedTools(CronJob job, {List<String>? before}) =>
      _named.keep(job, _namedFor(job), before: before);

  @override
  List<String> onCardOf(CronJob job, List<String> toolsets) {
    final known = _toolsFor(job.agentId);
    return [
      for (final name in _named.onCard(job, toolsets, _namedFor(job)))
        // What these may use is named one by one.
        if (known[name]?.namingAction == null) name,
    ];
  }

  /// The tools of [job] that need a permission, which naming a toolset is.
  Iterable<Tool> _namedFor(CronJob job) =>
      _toolsFor(job.agentId).values.where(NamedTools.isGivenBySet);

  /// Shows what routines may do through their toolsets as permissions, those of
  /// tools that were not there before too.
  void _completeRoutines() {
    for (final job in _kernel.store.cron.jobs()) {
      if (job.toolsets == null || !_named.complete(job, _namedFor(job))) {
        continue;
      }
      _kernel
        ..changed(Catalog.tools, agentId: job.agentId)
        ..changed(Catalog.cron, agentId: job.agentId);
    }
  }

  @override
  List<ToolDescriptor> offer(
    AgentProfile agent, {
    required Principal by,
    String? sessionId,
    Set<String>? toolsets,
  }) => [
    for (final tool in _toolsFor(agent.id).values)
      if (tool.descriptor.isEager &&
          tool.isAvailable(by) &&
          _policy.mayOffer(
            tool,
            agent,
            by,
            sessionId: sessionId,
            toolsets: toolsets,
          ))
        tool.descriptor,
  ]..sort((a, b) => a.name.compareTo(b.name));

  @override
  List<ToolDescriptor> described(List<String> names) {
    final tools = _toolsFor(null);
    return [for (final name in names) ?tools[name]?.descriptor];
  }

  /// The tools this conversation has in its list, without those that find
  /// others.
  List<ToolDescriptor> _listedFor(ToolContext context) {
    final agent = _kernel.agents.find(context.agentId);
    if (agent == null) return const [];
    final sessionId = context.sessionId;
    final names = sessionId == null
        ? null
        : _kernel.store.sessions.frame(sessionId).toolNames;
    return [
      for (final tool in _toolsFor(agent.id).values)
        if (tool.descriptor.toolset != 'discovery' &&
            (names?.contains(tool.name) ?? tool.descriptor.isEager) &&
            tool.isAvailable(context.principal) &&
            _policy.mayOffer(
              tool,
              agent,
              context.principal,
              sessionId: sessionId,
            ))
          tool.descriptor,
    ];
  }

  /// What `tool_search` may show: everything that is not offered from the start
  /// and that this conversation could use.
  Future<List<ToolDescriptor>> _deferredFor(ToolContext context) async {
    final agent = _kernel.agents.find(context.agentId);
    if (agent == null) return const [];
    if (_kernel.mcp case final McpToolSource mcp) {
      await mcp.prepare(agent.id, context.cancel);
    }
    // What became usable after the conversation began is not in its list, which
    // stays the same until it ends.
    final sessionId = context.sessionId;
    final listed = sessionId == null
        ? null
        : _kernel.store.sessions.frame(sessionId).toolNames;
    return [
      for (final tool in _toolsFor(agent.id).values)
        if ((!tool.descriptor.isEager ||
                listed != null && !listed.contains(tool.name)) &&
            tool.isAvailable(context.principal) &&
            _policy.mayOffer(
              tool,
              agent,
              context.principal,
              sessionId: context.sessionId,
            ))
          tool.descriptor,
    ];
  }

  @override
  ({ToolMatch? match, ToolMiss? miss, String message}) match(
    ToolCallPart call, {
    required AgentProfile agent,
    required Principal by,
  }) {
    final tools = _toolsFor(agent.id);
    return resolveCall(
      call,
      tools: tools,
      usable: () => [
        for (final tool in tools.values)
          if (tool.isAvailable(by) && _policy.mayOffer(tool, agent, by))
            tool.descriptor,
      ],
    );
  }

  @override
  bool canJoin(ToolMatch next, List<ToolMatch> running, String workspace) =>
      canRunTogether(next, running, workspace);

  @override
  Future<ToolResult> execute(
    ToolMatch match,
    ToolContext context, {
    void Function()? onStart,
  }) {
    if (context.turnId case final turnId? when _usesPhone(match.tool)) {
      _hostTurns.add(turnId);
    }
    return _executor.execute(match, context, onStart: onStart);
  }

  static bool _usesPhone(Tool tool) => switch (tool) {
    BatchTool(:final matches) => matches.any((match) => _usesPhone(match.tool)),
    _ => tool is HostToolAdapter,
  };

  @override
  void forgetSession(String sessionId) {
    _states.forget(sessionId);
    _given.forget(sessionId);
    // A conversation that only starts over may still refer to its files.
    if (_kernel.store.sessions.find(sessionId) == null) {
      _shaper.spill.forget(sessionId);
    }
  }

  @override
  void historyShortened(String sessionId, {required Set<String> whole}) {
    // A call of a batch stands in the result of the batch.
    bool isWhole(String? callId) =>
        callId != null &&
        (whole.contains(callId) ||
            whole.any((id) => callId.startsWith('$id-')));
    final state = _states.of(sessionId);
    state.guard.forgetResults();
    state.files.keepOnly(isWhole);
  }

  // For clients

  @override
  Future<ToolResult> invoke(
    String name,
    JsonMap arguments, {
    required String agentId,
    required Principal by,
    CancelToken? cancel,
  }) {
    final call = _invoke(
      name,
      arguments,
      agentId: agentId,
      by: by,
      cancel: cancel,
    );
    late final Future<void> end;
    end = call
        .then<void>((_) {}, onError: (Object _) {})
        .whenComplete(() => _invocations.remove(end));
    _invocations.add(end);
    return call;
  }

  Future<ToolResult> _invoke(
    String name,
    JsonMap arguments, {
    required String agentId,
    required Principal by,
    required CancelToken? cancel,
  }) async {
    final agent = _kernel.agents.find(agentId);
    if (agent == null) {
      return ToolResult.error('No agent "$agentId".', wasExecuted: false);
    }
    final tool = _toolsFor(agent.id)[name];
    if (tool == null) {
      return ToolResult.error('No tool "$name".', wasExecuted: false);
    }
    final checked = checkCall(tool, arguments);
    if (checked.arguments == null) {
      return ToolResult.error(checked.problem!, wasExecuted: false);
    }
    final token = _life.child();
    final unlink = cancel?.onCancel(token.cancel);
    final lease = await _kernel.host.leases.acquire(WorkKind.toolProcess);
    unawaited(
      lease.expired.then((_) => token.cancel('The system stopped the work.')),
    );
    final callId = 'invoke-${randomHex(6)}';
    try {
      return await _executor.execute(
        ToolMatch(
          call: ToolCallPart(
            id: callId,
            name: tool.name,
            argumentsJson: canonicalJson(checked.arguments),
          ),
          tool: tool,
          arguments: checked.arguments!,
        ),
        ToolContext(
          agentId: agent.id,
          principal: by,
          workspace: agent.workspace,
          cancel: token,
          callId: callId,
          say: _kernel.say,
        ),
      );
    } on CancelledException catch (error) {
      cancel?.throwIfCancelled();
      return ToolResult.error(error.reason ?? 'It was cancelled.');
    } finally {
      unlink?.call();
      token.dispose();
      try {
        await lease.release();
      } on Exception catch (error, stack) {
        _log.warning('A work lease could not be released', error, stack);
      }
    }
  }
}
