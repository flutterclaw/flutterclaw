import 'package:fc_core/fc_core.dart';

import '../../api/cron.dart';
import '../../api/principal.dart';
import '../../api/prompt.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../../services/cron/schedule_text.dart';
import '../schema.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import '../tool_traits.dart';
import 'message_targets.dart';

/// `cronjob_manage`: reminders and routines.
final class CronjobTool extends Tool
    implements OwnerOnly, NamesTargets, WritesStandingText {
  CronjobTool(this._kernel);

  /// Toolsets that let a routine do no more than any routine may. Naming
  /// another one is a permission for the time when nobody can be asked.
  static const Set<String> _harmlessToolsets = {
    'files', 'memory', 'skills', 'planning', 'terminal', 'media', //
    'automation', 'discovery',
  };

  final Kernel _kernel;

  @override
  final ToolDescriptor descriptor = ToolDescriptor(
    name: 'cronjob_manage',
    description:
        'Schedule reminders, follow-ups and checks: once, a few times or '
        'again and again. Prefer one run or a few, at hours when the user is '
        'awake. A run has a conversation of its own that knows nothing of this '
        'one, so write a complete prompt; it cannot ask questions, and its '
        'final answer is what the user gets ([SILENT] sends nothing). The '
        "system may start a run late. Use 'list' to find a job_id, and change "
        'a job instead of making a similar one.',
    parameters: schema(
      {
        'action': oneOf(
          const [
            'create', 'list', 'update', 'pause', 'resume', 'remove', 'run', //
            'runs',
          ],
          "What to do. create needs schedule and prompt; 'run' starts a job "
          "now; 'runs' shows how the last runs went.",
        ),
        'job_id': text('The job, for everything but create and list.'),
        'schedule': text(
          "'in 30m' or '2027-06-01T09:00' for once; 'every 2h', 'weekdays at "
          "9am' or cron syntax such as '0 9 * * *' for again and again.",
        ),
        'prompt': text('The task. For run: something to add this time only.'),
        'name': text('A short name.'),
        'repeat': integer('Number of runs after which the job ends.', min: 1),
        'timezone': text(
          "Such as 'Europe/Madrid'; that of the phone if left "
          'out.',
        ),
        'deliver': text(
          "Where the answer goes: 'telegram:12345' or another chat, or 'local' "
          'to keep it in the app. The current chat if left out.',
        ),
        'skills': list(text(), 'Skills to load before the prompt.'),
        'enabled_toolsets': list(
          text(),
          'Toolsets the job may use without asking, such as messaging or '
          'calendar. Name only what the prompt needs.',
        ),
      },
      required: ['action'],
    ),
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
    'list' || 'runs' => ToolRisk.read,
    'remove' => ToolRisk.control,
    'create' || 'update' || 'run' =>
      _permissions(arguments).isNotEmpty
          ? ToolRisk.control
          : _isElsewhere(arguments)
          ? ToolRisk.outbound
          : ToolRisk.write,
    _ => ToolRisk.write,
  };

  CronJob? _jobOf(JsonMap arguments) {
    final id = arguments.text('job_id')?.trim();
    return id == null ? null : _kernel.cron.find(id);
  }

  /// Whether the call gives an existing routine something else to do. Then what
  /// the user once allowed it has to be allowed again: the permission was for
  /// the old task.
  static bool _changesTask(JsonMap arguments) =>
      arguments.text('prompt') != null || arguments['skills'] != null;

  /// What the routine may do unasked after this call and the user has not agreed
  /// to for this task.
  List<String> _permissions(JsonMap arguments) {
    final named = arguments['enabled_toolsets'] == null
        ? _changesTask(arguments)
              ? _jobOf(arguments)?.toolsets ?? const <String>[]
              : const <String>[]
        : arguments.strings('enabled_toolsets');
    return [
      for (final name in named)
        if (!_harmlessToolsets.contains(name)) name,
    ];
  }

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
  ToolActionSummary describe(JsonMap arguments) {
    final action = _actionOf(arguments);
    final id = arguments.text('job_id');
    final job = _jobOf(arguments);
    final target = job?.deliver;
    final permissions = _permissions(arguments);
    return ToolActionSummary(
      action: [
        oneLine(
          '$action ${job?.name ?? arguments.text('name') ?? id ?? ''}',
          300,
        ),
        if (arguments.text('schedule') case final schedule?)
          'When: ${oneLine(schedule, 200)}',
        if (arguments.text('deliver') case final deliver?)
          'To: ${oneLine(deliver, 200)}'
        else if (target != null)
          'To: ${addressOf(target)}',
        if (permissions.isNotEmpty)
          'May use without asking: ${oneLine(permissions.join(', '), 500)}',
        if (arguments.strings('skills') case final skills
            when skills.isNotEmpty)
          'Skills: ${oneLine(skills.join(', '), 500)}',
        if (arguments.text('prompt') case final prompt?)
          'Task: ${movedIn(prompt, maxLength: 3000)}',
      ].join('\n'),
      explanation: switch (action) {
        'remove' => 'Deletes a routine.',
        'create' || 'update' || 'run' when permissions.isNotEmpty =>
          'Sets up a routine that may do more than usual while nobody watches.',
        'create' || 'update' => 'Sets up a routine.',
        _ => 'Manages routines.',
      },
      // Permissions and recipients are decided one by one.
      scope: riskOf(arguments) == ToolRisk.write ? 'routines' : null,
      scopeLabel: 'setting up routines',
      facts: ActionFacts(
        operation: action,
        recipients: [?_recipientOf(arguments)],
        canBeUndone: switch (action) {
          'remove' || 'run' => false,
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
      case 'list':
        final jobs = _kernel.cron.jobs(agentId: context.agentId);
        return ToolResult(
          text: jobs.isEmpty
              ? 'There are no routines.'
              : canonicalJson({'jobs': jobs.map(_view).toList()}),
          summary: '${jobs.length} routines',
        );
    }
    final id = arguments.text('job_id')?.trim();
    if (id == null) throw ToolFailure('$action needs a job_id.');
    final job = _kernel.cron.find(id);
    if (job == null || job.agentId != context.agentId) {
      throw ToolFailure('There is no routine "$id". Use action "list".');
    }
    switch (action) {
      case 'update':
        return _saved(
          await _kernel.cron.save(_changed(job, arguments, context)),
          'Changed',
        );
      case 'pause':
        return _saved(
          await _kernel.cron.save(job.copyWith(state: CronJobState.paused)),
          'Paused',
        );
      case 'resume':
        return _saved(
          await _kernel.cron.save(job.copyWith(state: CronJobState.active)),
          'Resumed',
        );
      case 'remove':
        await _kernel.cron.delete(id);
        return ToolResult(
          text: 'Deleted the routine "${job.name}".',
          summary: 'Deleted ${job.name}',
        );
      case 'run':
        final run = await _kernel.cron.trigger(
          id,
          requestId: context.callId ?? newUuidHex(),
          extraPrompt: arguments.text('prompt'),
          by: context.principal,
        );
        return ToolResult(
          text:
              'The routine "${job.name}" runs in the background now '
              '(${run.status}). Its answer is delivered as usual; do not wait '
              'for it.',
          summary: 'Started ${job.name}',
        );
      case 'runs':
        return ToolResult(
          text: canonicalJson({
            'runs': [
              for (final run in _kernel.cron.runs(id, limit: 10))
                withoutNulls({
                  'status': run.status,
                  'scheduled_for': run.scheduledFor.toIso8601String(),
                  'ended_at': run.endedAt?.toIso8601String(),
                  'summary': run.summary == null
                      ? null
                      : oneLine(run.summary!, 300),
                  'error': run.error,
                  'session_id': run.sessionId,
                }),
            ],
          }),
        );
    }
    throw ToolFailure('The action "$action" is not known.');
  }

  Future<ToolResult> _create(JsonMap arguments, ToolContext context) async {
    final prompt = arguments.text('prompt');
    final schedule = arguments.text('schedule');
    if (prompt == null || schedule == null) {
      throw const ToolFailure('create needs a schedule and a prompt.');
    }
    final toolsets = arguments.strings('enabled_toolsets');
    final job = await _kernel.cron.create(
      CronDraft(
        agentId: context.agentId,
        prompt: prompt,
        schedule: _schedule(schedule, arguments),
        name: arguments.text('name'),
        deliver: _target(arguments, context),
        toolsets: toolsets.isEmpty ? null : _withBasics(toolsets),
        skills: arguments.strings('skills'),
        repeatLimit: arguments.integer('repeat'),
        originSessionId: context.sessionId,
      ),
      by: context.principal,
    );
    return _saved(job, 'Created');
  }

  CronJob _changed(CronJob job, JsonMap arguments, ToolContext context) {
    final schedule = arguments.text('schedule');
    final timeZone = arguments.text('timezone');
    final current = job.schedule;
    return job.copyWith(
      name: arguments.text('name'),
      prompt: arguments.text('prompt'),
      schedule: schedule != null
          ? _schedule(schedule, arguments)
          : timeZone != null && current is RunOnCron
          ? RunOnCron(current.expression, timeZone: timeZone)
          : null,
      deliver: arguments.containsKey('deliver')
          ? _target(arguments, context)
          : job.deliver,
      repeatLimit: arguments.integer('repeat') ?? job.repeatLimit,
      skills: arguments['skills'] == null ? null : arguments.strings('skills'),
      toolsets: arguments['enabled_toolsets'] == null
          ? job.toolsets
          : arguments.strings('enabled_toolsets').isEmpty
          ? null
          : _withBasics(arguments.strings('enabled_toolsets')),
    );
  }

  /// Naming one toolset must not take the ordinary ones away.
  static List<String> _withBasics(List<String> toolsets) =>
      {..._harmlessToolsets, ...toolsets}.toList();

  CronSchedule _schedule(String text, JsonMap arguments) => parseScheduleText(
    text,
    now: _kernel.now,
    timeZone: arguments.text('timezone'),
    phoneZone: _kernel.host.status.timeZone,
  );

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

  static ToolResult _saved(CronJob job, String verb) => ToolResult(
    text: '$verb: ${canonicalJson(_view(job))}',
    summary: '$verb ${job.name}',
    data: {'job_id': job.id},
  );

  static JsonMap _view(CronJob job) => withoutNulls({
    'job_id': job.id,
    'name': job.name,
    'prompt': oneLine(job.prompt, 300),
    'schedule': job.schedule.toJson(),
    'state': job.state.name,
    'next_run_at': job.nextRunAt?.toIso8601String(),
    'last_run_at': job.lastRunAt?.toIso8601String(),
    'last_status': job.lastStatus,
    'last_error': job.lastError,
    'deliver': job.deliver == null ? 'local' : addressOf(job.deliver!),
    'repeat': job.repeatLimit,
    'runs': job.runCount,
    'skills': job.skills.isEmpty ? null : job.skills,
    'enabled_toolsets': job.toolsets,
  });
}
