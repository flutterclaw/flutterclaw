import 'package:fc_core/fc_core.dart';

import '../../api/catalog.dart';
import '../../api/cron.dart';
import '../../api/principal.dart';
import '../../api/prompt.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../../mcp/mcp_moved_routines.dart';
import '../../services/cron/cron_notices.dart' show tellSwitchedByRun;
import '../../services/cron/run_reports.dart';
import '../../services/cron/trigger_text.dart';
import '../policy/surface_resolver.dart' show everyToolset, originOf;
import '../text_window.dart';
import '../tool_failure.dart';
import '../tool_traits.dart';
import 'cronjob_schedule.dart';
import 'cronjob_words.dart';
import 'message_targets.dart';
import 'routine_apps.dart';
import 'routine_names.dart';

/// `cronjob_manage`: routines.
final class CronjobTool extends Tool
    implements
        LooksUpCalls,
        MayBeDecidedOnPhone,
        OwnerOnly,
        NamesTargets,
        WritesStandingText,
        OpensAddresses,
        HasVariableTrust,
        HasRiskByPlace,
        NeedsConsent {
  CronjobTool(this._kernel, Iterable<Tool> Function(String? agentId) toolsOf)
    : _apps = RoutineApps(_kernel),
      _names = RoutineNames(_kernel, toolsOf);

  final Kernel _kernel;
  final RoutineApps _apps;
  final RoutineNames _names;

  String? get _phoneZone => _kernel.host.status.timeZone;

  @override
  final ToolDescriptor descriptor = ToolDescriptor(
    name: 'cronjob_manage',
    description:
        'Schedule tasks for later: once, a few times, again and again, or when '
        'something happens. Each run asks a model and needs the network, so '
        'plain reminders belong to notify, where it is offered. Prefer one run '
        'or a few, at hours when the user is awake. A run has a conversation '
        'of its own that knows nothing of this one, so write a complete '
        'prompt; it cannot ask questions, and its '
        'final answer is what the user gets ([SILENT] sends nothing). The '
        "system may start a run late. Use 'list' to find a job_id, and change "
        'a job instead of making a similar one.',
    parameters: cronjobParameters,
    toolset: 'automation',
    risk: ToolRisk.write,
    surfaces: const {
      Surface.app,
      Surface.client,
      Surface.directMessage,
      Surface.scheduled,
    },
  );

  static String _actionOf(JsonMap arguments) =>
      arguments.str('action')?.trim() ?? '';

  @override
  ToolRisk riskOf(JsonMap arguments) => switch (_actionOf(arguments)) {
    'list' || 'runs' || 'look' => ToolRisk.read,
    'remove' => ToolRisk.control,
    'create' || 'update' || 'run' || 'resume' =>
      _permissions(arguments).isNotEmpty ||
              _keptApps(arguments).isNotEmpty ||
              RoutineApps.areNamedIn(arguments) ||
              needsConsent(arguments)
          ? ToolRisk.control
          : _isElsewhere(arguments)
          ? ToolRisk.outbound
          : ToolRisk.write,
    _ => ToolRisk.write,
  };

  /// A routine that is done may end itself, which does no more than pausing it.
  /// [run] refuses to delete another one.
  @override
  ToolRisk riskHere(JsonMap arguments, ToolContext context) =>
      _actionOf(arguments) == 'remove' && _isInRoutine(context)
      ? ToolRisk.write
      : riskOf(arguments);

  bool _isInRoutine(ToolContext context) =>
      originOf(_kernel, context.principal, context.sessionId).surface ==
      Surface.scheduled;

  /// Ends the routine this run belongs to. Deleting it would stop the run, and
  /// its answer would be lost.
  Future<ToolResult> _end(CronJob job, ToolContext context) async {
    final top = originOf(_kernel, context.principal, context.sessionId);
    final own = top.sessionId == null
        ? null
        : _kernel.store.cron.jobOf(top.sessionId!);
    if (own != job.id) {
      throw ToolFailure(
        'A routine cannot delete another one, so nothing was changed. In a '
        "routine, 'remove' only ends the routine itself"
        "${own == null ? '' : ' (job_id "$own")'}. You can use 'pause' for "
        'others, and tell the user which of them to delete.',
      );
    }
    await _kernel.cron.save(
      job.copyWith(state: CronJobState.completed),
      by: _agentOf(context),
    );
    return ToolResult(
      text:
          'The routine "${job.name}" ends with this run, and no other follows. '
          'Your final reply still arrives. The user can turn it on again.',
      summary: context.say('Ended: {name}', {'name': job.name}),
    );
  }

  /// Pauses [job], or turns it on again.
  Future<CronJob> _switched(
    CronJob job,
    CronJobState state,
    ToolContext context,
  ) async {
    final saved = await _kernel.cron.save(
      job.copyWith(state: state),
      by: _agentOf(context),
    );
    final top = originOf(_kernel, context.principal, context.sessionId);
    if (top.sessionId case final run? when saved.state != job.state) {
      tellSwitchedByRun(_kernel, saved, run);
    }
    return saved;
  }

  CronJob? _jobOf(JsonMap arguments) {
    final id = arguments.text('job_id')?.trim();
    return id == null ? null : _kernel.cron.find(id);
  }

  /// Whether the call gives an existing routine something else to do. Then what
  /// the user once allowed it has to be allowed again: the permission was for
  /// the old task.
  static bool _changesTask(JsonMap arguments) =>
      arguments.text('prompt') != null ||
      arguments['skills'] != null ||
      // What others write becomes a part of the task.
      arguments['when'] != null;

  /// What the routine may do unasked after this call and the user has not agreed
  /// to for this task.
  List<String> _permissions(JsonMap arguments) {
    final job = _changesTask(arguments) ? _jobOf(arguments) : null;
    final given = _namesIn(arguments, _jobOf(arguments))?.names;
    final telling = RoutineNames.telling(given ?? job?.toolsets ?? const []);
    return [
      if (job == null)
        ...telling
      else ...{
        ..._kernel.toolBox.onCardOf(job, telling),
        if (given != null) ..._names.toolsIn(telling, job),
      },
      // What it gets with the first contact holds for the new task as well.
      if (job != null) ...McpMovedRoutines(_kernel).waitingFor(job.id),
      if (job != null)
        for (final rule in _rulesOf(job)) ?rule.site,
    ];
  }

  /// What the call names for its routine, or null when it says nothing about it.
  ({List<String> names, String? problem})? _namesIn(
    JsonMap arguments,
    CronJob? job, {
    String? agentId,
  }) =>
      arguments['enabled_toolsets'] == null ||
          !const {'create', 'update'}.contains(_actionOf(arguments))
      ? null
      : _names.read(
          arguments.strings('enabled_toolsets'),
          job: job,
          agentId: agentId,
        );

  /// The same as it is stored. Null stands for what every routine has. Naming a
  /// tool lets the routine use it unasked and must not take away the others, such
  /// as searching the web.
  List<String>? _toolsetsIn(
    JsonMap arguments,
    CronJob? job,
    ToolContext context,
  ) {
    final read = _namesIn(arguments, job, agentId: context.agentId);
    if (read == null) return job?.toolsets;
    if (read.problem case final problem?) throw ToolFailure(problem);
    return read.names.isEmpty ? null : {everyToolset, ...read.names}.toList();
  }

  /// In the same way the apps it may use, in words, unless the call names others.
  List<String> _keptApps(JsonMap arguments) {
    final job = _changesTask(arguments) ? _jobOf(arguments) : null;
    return [
      if (job != null && !RoutineApps.areNamedIn(arguments))
        for (final rule in _rulesOf(job))
          if (_apps.isOne(rule)) rule.label,
    ];
  }

  Iterable<ApprovalRule> _rulesOf(CronJob job) => _kernel.store.rules
      .all(agentId: job.agentId)
      .where((rule) => rule.routineId == job.id);

  @override
  bool get looksUpScope => false;

  @override
  bool mayBeDecidedOnPhone(JsonMap arguments) =>
      RoutineApps.areNamedIn(arguments);

  @override
  Future<ToolActionSummary> lookUp(
    JsonMap arguments,
    ToolContext context,
  ) async {
    final own = describe(arguments, context.say);
    final job = _jobOf(arguments);
    // Before anybody is asked about a change that is not going to happen.
    final problem =
        _namesIn(arguments, job, agentId: context.agentId)?.problem ??
        (job != null && _actionOf(arguments) == 'update'
            ? promptProblem(job, arguments)
            : null);
    if (problem != null) {
      return ToolActionSummary(
        action: own.action,
        explanation: own.explanation,
        obstacle: problem,
      );
    }
    if (!RoutineApps.areNamedIn(arguments)) return own;
    return _apps.shown(own, arguments, context);
  }

  /// Null when there is none or it cannot be read, which [run] explains.
  static CronTrigger? _triggerIn(JsonMap arguments) =>
      switch (arguments.object('when')) {
        final json? => CronTrigger.tryParse(json),
        null => null,
      };

  /// An address in the network of the user that this call would let a routine
  /// open from now on.
  Uri? _homePageOf(JsonMap arguments) =>
      switch (_actionOf(arguments) == 'resume'
      ? switch (_jobOf(arguments)?.schedule) {
          RunWhen(:final trigger) => trigger,
          _ => null,
        }
      : _triggerIn(arguments)) {
        PageChanged(isHome: true, :final url) => url,
        _ => null,
      };

  /// Agents must not get into the network of the user by themselves. Somebody
  /// agrees to each address, whatever is allowed otherwise.
  @override
  bool needsConsent(JsonMap arguments) => _homePageOf(arguments) != null;

  /// What a page, a file or an inbox says.
  @override
  bool returnsUntrustedText(JsonMap arguments, ToolResult result) =>
      _actionOf(arguments) == 'look' && !result.isError;

  /// The page is asked for again and again, so its address goes out.
  @override
  List<WebRequest> requestsOf(JsonMap arguments) => [
    if (_triggerIn(arguments) case PageChanged(:final url)) WebRequest(url),
  ];

  /// Whether what the call says goes to another chat than that of the user.
  bool _isElsewhere(JsonMap arguments) {
    final deliver = arguments.text('deliver')?.trim();
    if (deliver != null) return deliver != 'local' && deliver != 'origin';
    final job = _changesTask(arguments) ? _jobOf(arguments) : null;
    final target = job?.deliver;
    if (job == null || target == null) return false;
    final origin = job.originSessionId == null
        ? null
        : _kernel.sessions.find(job.originSessionId!);
    return origin == null ||
        origin.source != target.channel ||
        origin.chatId != target.chatId;
  }

  /// Who gets what the routine says, unless it is the user.
  String? _recipientOf(JsonMap arguments) {
    if (!_isElsewhere(arguments)) return null;
    final deliver =
        arguments.text('deliver') ??
        switch (_jobOf(arguments)?.deliver) {
          final target? => addressOf(target),
          null => '',
        };
    try {
      return resolveTarget(_kernel, deliver).label;
    } on ToolFailure {
      return deliver;
    }
  }

  @override
  ArgumentNames namesIn(JsonMap arguments) {
    final deliver = arguments.text('deliver')?.trim();
    final target = _changesTask(arguments) ? _jobOf(arguments)?.deliver : null;
    return {
      if (deliver != null && deliver != 'local' && deliver != 'origin')
        'deliver': [namesOfTarget(_kernel, deliver)]
      else if (deliver == null && target != null)
        'deliver': [namesOfTarget(_kernel, addressOf(target))],
    };
  }

  @override
  bool writesStandingText(JsonMap arguments, ToolContext context) =>
      const {'create', 'update', 'run'}.contains(_actionOf(arguments));

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) {
    final action = _actionOf(arguments);
    final id = arguments.text('job_id');
    final job = _jobOf(arguments);
    final target = job?.deliver;
    final permissions = _permissions(arguments);
    final apps = _keptApps(arguments);
    return ToolActionSummary(
      action: [
        cronjobDeed(
          say,
          action,
          oneLine(job?.name ?? arguments.text('name') ?? id ?? '', 300),
        ),
        if (shownTimes(
              arguments,
              now: _kernel.now,
              present: action == 'update' ? job?.schedule : null,
            )
            case final times?)
          say('When: {time}', {'time': oneLine(times, 200)}),
        if (_triggerIn(arguments) case final trigger?)
          say('When: {time}', {
            'time': oneLine(
              describeTrigger(
                trigger,
                say,
                nameOf: (id) => _kernel.cron.find(id)?.name,
              ),
              500,
            ),
          }),
        if (const {'create', 'update'}.contains(action))
          ?shownRepeat(arguments, say, present: job?.repeatLimit),
        if (_homePageOf(arguments) case final url?)
          say('May open this address in your network again and again: {url}', {
            'url': oneLine('$url', 500),
          }),
        ?switch (arguments.text('deliver')?.trim()) {
          'local' => say('The answers stay in the app'),
          'origin' => say('The answers go to this chat'),
          final deliver? => say('To: {name}', {'name': oneLine(deliver, 200)}),
          null when target != null => say('To: {name}', {
            'name': addressOf(target),
          }),
          null => null,
        },
        if (permissions.isNotEmpty)
          say('May use without asking: {names}', {
            'names': _names.shown(permissions, say),
          }),
        if (apps.isNotEmpty) shownApps(say, apps),
        if (arguments.strings('skills') case final skills
            when skills.isNotEmpty)
          say('Skills: {names}', {'names': oneLine(skills.join(', '), 500)}),
        if (arguments.text('prompt') case final prompt?)
          say('Task: {text}', {
            'text': movedIn(prompt, maxLength: 3000, say: say),
          }),
      ].join('\n'),
      explanation: switch (action) {
        'remove' => say('Deletes a routine.'),
        'create' || 'update' || 'run'
            when permissions.isNotEmpty ||
                apps.isNotEmpty ||
                RoutineApps.areNamedIn(arguments) =>
          say(
            'Sets up a routine that may do more than usual while nobody watches.',
          ),
        'create' || 'update' || 'resume' when needsConsent(arguments) => say(
          'Lets a routine look at a device in your own network.',
        ),
        'create' || 'update' => say('Sets up a routine.'),
        _ => say('Manages routines.'),
      },
      // Permissions and recipients are decided one by one.
      scope: riskOf(arguments) == ToolRisk.write ? 'routines' : null,
      scopeLabel: say('setting up routines'),
      facts: ActionFacts(
        operation: action,
        recipients: [?_recipientOf(arguments)],
        canBeUndone: switch (action) {
          'remove' || 'run' || 'stop' => false,
          'create' => true,
          _ => null,
        },
      ),
    );
  }

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    final action = _actionOf(arguments);
    switch (action) {
      case 'create':
        return _create(arguments, context);
      case 'list' when arguments.text('job_id') == null:
        final jobs = _kernel.cron.jobs(agentId: context.agentId);
        return ToolResult(
          text: jobs.isEmpty
              ? 'There are no routines.'
              : cronjobList(
                  jobs,
                  phoneZone: _phoneZone,
                  unsentOf: _kernel.cron.lastUnsentOf,
                ),
          summary: context.say('Routines: {count}', {'count': jobs.length}),
        );
    }
    final id = arguments.text('job_id')?.trim();
    if (id == null) throw ToolFailure('$action needs a job_id.');
    final job = _kernel.cron.find(id);
    if (job == null || job.agentId != context.agentId) {
      throw ToolFailure('There is no routine "$id". Use action "list".');
    }
    final by = _agentOf(context);
    switch (action) {
      case 'list':
        return ToolResult(
          text: cronjobList(
            [job],
            phoneZone: _phoneZone,
            unsentOf: _kernel.cron.lastUnsentOf,
            whole: true,
          ),
          summary: context.say('Looked at: {name}', {'name': job.name}),
        );
      case 'update':
        if (promptProblem(job, arguments) case final problem?) {
          throw ToolFailure(problem);
        }
        final apps = _apps.allowedFor(arguments, context);
        final saved = await _kernel.cron.save(
          _changed(job, arguments, context),
          by: by,
        );
        _apps.keep(saved, apps);
        _giveAgain(saved, arguments);
        return cronjobSaved(
          saved,
          'Changed',
          context.say('Changed: {name}', {'name': job.name}),
          phoneZone: _phoneZone,
          isKnown: arguments.text('prompt') != null,
          notes: [
            ?keptZone(
              arguments,
              before: job.schedule,
              after: saved.schedule,
              phoneZone: _phoneZone,
            ),
            ?staysOver(arguments, job),
          ],
          missing: _names.missingFor(saved, context.sessionId, context.say),
          look: _hasSameSchedule(saved, job) ? null : await _firstLook(saved),
        );
      case 'pause':
        return cronjobSaved(
          await _switched(job, CronJobState.paused, context),
          'Paused',
          context.say('Paused: {name}', {'name': job.name}),
          phoneZone: _phoneZone,
        );
      case 'resume':
        return cronjobSaved(
          await _switched(job, CronJobState.active, context),
          'Resumed',
          context.say('Resumed: {name}', {'name': job.name}),
          phoneZone: _phoneZone,
        );
      case 'remove':
        if (_isInRoutine(context)) return _end(job, context);
        await _kernel.cron.delete(id);
        return ToolResult(
          text: 'Deleted the routine "${job.name}".',
          summary: context.say('Deleted: {name}', {'name': job.name}),
        );
      case 'run':
        final asker = RunReports.askerOf(_kernel, context);
        final isTold =
            asker != null && RunReports.leftFor(_kernel, asker.sessionId) > 0;
        final run = await _kernel.cron.trigger(
          id,
          requestId: context.callId ?? newUuidHex(),
          extraPrompt: arguments.text('prompt'),
          by: context.principal,
          asker: asker,
        );
        return ToolResult(
          text:
              'The routine "${job.name}" runs in the background now '
              '(${run.status}). Its answer is delivered as usual; do not wait '
              'for it.'
              '${isTold
                  ? ' You are told here when it fails or its result does not arrive, so end '
                        'your turn after you have said that it runs.'
                  : asker != null
                  ? ' You hear how it went only with the next message of the user.'
                  : ''}',
          summary: context.say('Started: {name}', {'name': job.name}),
        );
      case 'stop':
        final wasRunning = await _kernel.cron.cancel(id);
        return ToolResult(
          text: wasRunning
              ? 'Stopped the run of "${job.name}".'
              : 'The routine "${job.name}" is not running.',
          summary: wasRunning
              ? context.say('Stopped: {name}', {'name': job.name})
              : null,
        );
      case 'look':
        return cronjobLook(
          await _kernel.cron.triggers.lookNow(id),
          job.name,
          context,
        );
      case 'runs':
        return cronjobRuns(
          _kernel.cron.runs(id, limit: 10),
          phoneZone: _phoneZone,
          unsentOf: _kernel.cron.unsentOf,
        );
    }
    throw ToolFailure('The action "$action" is not known.');
  }

  /// The agent as the one who changes a routine, with the rights of the person
  /// it works for.
  Principal _agentOf(ToolContext context) => Principal(
    id: CronChange.agent(context.agentId),
    surface: context.principal.rulesOf,
    label: _kernel.agents.find(context.agentId)?.name ?? '',
  );

  Future<ToolResult> _create(JsonMap arguments, ToolContext context) async {
    final apps = _apps.allowedFor(arguments, context);
    final prompt = arguments.text('prompt');
    final schedule = _schedule(arguments);
    if (prompt == null || schedule == null) {
      throw const ToolFailure(
        'create needs a prompt, and either schedule or when.',
      );
    }
    final job = await _kernel.cron.create(
      CronDraft(
        agentId: context.agentId,
        prompt: prompt,
        schedule: schedule,
        name: arguments.text('name'),
        deliver: _target(arguments, context),
        toolsets: _toolsetsIn(arguments, null, context),
        skills: arguments.strings('skills'),
        repeatLimit: repeatIn(arguments),
        originSessionId: context.sessionId,
      ),
      by: _agentOf(context),
    );
    _apps.keep(job, apps);
    return cronjobSaved(
      job,
      'Created',
      context.say('Created: {name}', {'name': job.name}),
      phoneZone: _phoneZone,
      isKnown: true,
      missing: _names.missingFor(job, context.sessionId, context.say),
      look: await _firstLook(job),
    );
  }

  /// What the routine sees of the page or file that it watches from now on.
  Future<({String text, String quote})?> _firstLook(CronJob job) async {
    if (job case CronJob(
      state: CronJobState.active,
      schedule: RunWhen(trigger: PageChanged() || FileChanged()),
    )) {
      // The routine is stored already. A call that took too long would read as if
      // it were not, and the model would make another one.
      return firstLookWords(
        await _kernel.cron.triggers
            .firstLook(job.id)
            .timeout(const Duration(seconds: 20), onTimeout: () => null),
      );
    }
    return null;
  }

  static bool _hasSameSchedule(CronJob a, CronJob b) =>
      canonicalJson(a.schedule.toJson()) == canonicalJson(b.schedule.toJson());

  CronJob _changed(CronJob job, JsonMap arguments, ToolContext context) {
    return job.copyWith(
      name: arguments.text('name'),
      prompt: arguments.text('prompt'),
      schedule: _schedule(arguments, job.schedule),
      deliver: arguments.containsKey('deliver')
          ? _target(arguments, context)
          : job.deliver,
      repeatLimit: repeatIn(arguments, present: job.repeatLimit),
      skills: arguments['skills'] == null ? null : arguments.strings('skills'),
      toolsets: _toolsetsIn(arguments, job, context),
    );
  }

  /// The user has read the single tools of this call on its card, also one that
  /// they took from the routine before.
  void _giveAgain(CronJob job, JsonMap arguments) {
    final given = _namesIn(arguments, job)?.names;
    final tools = given == null ? const <String>[] : _names.toolsIn(given, job);
    if (tools.isEmpty) return;
    _kernel.toolBox.keepNamedTools(
      job,
      before: [
        for (final name in job.toolsets ?? const <String>[])
          if (!tools.contains(name)) name,
      ],
    );
  }

  /// Null when the call leaves that of the routine, [present], as it is.
  CronSchedule? _schedule(JsonMap arguments, [CronSchedule? present]) {
    if (arguments['when'] != null) {
      if (arguments.text('schedule') != null) {
        throw const ToolFailure('Give either schedule or when, not both.');
      }
      final trigger = _triggerIn(arguments);
      if (trigger == null) throw const ToolFailure(whenProblem);
      return RunWhen(trigger);
    }
    return timesIn(
      arguments,
      now: _kernel.now,
      present: present,
      phoneZone: _phoneZone,
    );
  }

  DeliveryTarget? _target(JsonMap arguments, ToolContext context) {
    final deliver = arguments.text('deliver')?.trim();
    if (deliver == 'local') return null;
    if (deliver != null && deliver != 'origin') {
      return resolveTarget(_kernel, deliver).target;
    }
    final session = context.sessionId == null
        ? null
        : _kernel.sessions.find(context.sessionId!);
    final chatId = session?.chatId;
    return session == null || chatId == null
        ? null
        : DeliveryTarget(
            channel: session.source,
            chatId: chatId,
            threadId: session.threadId,
          );
  }
}
