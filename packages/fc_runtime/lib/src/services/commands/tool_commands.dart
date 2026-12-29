import 'package:fc_core/fc_core.dart';

import '../../api/agent.dart';
import '../../api/catalog.dart';
import '../../api/cron.dart';
import '../../kernel/zones.dart';
import '../cron/cron_run_watch.dart';
import '../cron/schedule_text.dart';
import '../delivery/owners_chat.dart';
import '../memory/memory_text.dart';
import '../shared/text.dart';
import 'slash_command.dart';

/// Commands about tools, skills, memory and routines.
List<SlashCommand> toolCommands(Phrases say) => [
  SlashCommand(
    CommandInfo(
      name: 'tools',
      description: say('Show the tools of this agent'),
      category: 'Tools & Skills',
      aliases: ['toolsets'],
    ),
    _tools,
  ),
  SlashCommand(
    CommandInfo(
      name: 'skills',
      description: say('Show, search or manage skills'),
      arguments: say(
        '[search <text> | install <name> | enable <name> | disable <name> | '
        'remove <name>]',
      ),
      category: 'Tools & Skills',
    ),
    _skills,
  ),
  SlashCommand(
    CommandInfo(
      name: 'memory',
      description: say('Show what the agent remembers'),
      category: 'Tools & Skills',
      needsOwner: true,
    ),
    _memory,
  ),
  SlashCommand(
    CommandInfo(
      name: 'cron',
      description: say('Show or change routines'),
      arguments: say(
        '[list | pause <id> | resume <id> | run <id> | remove <id>]',
      ),
      category: 'Tools & Skills',
      needsOwner: true,
    ),
    _cron,
  ),
  SlashCommand(
    CommandInfo(
      name: 'loop',
      description: say('Do something again and again'),
      arguments: say('<interval> <task> [--times <n>]'),
      category: 'Tools & Skills',
      needsOwner: true,
    ),
    _loop,
  ),
];

Future<CommandOutcome> _tools(CommandCall call) async {
  final tools = call.kernel.tools.toolsOf(call.agent.id, by: call.by);
  final lines = <String>[];
  for (final toolset in call.kernel.tools.toolsets) {
    final own = [
      for (final tool in tools)
        if (tool.descriptor.toolset == toolset.id) tool,
    ];
    if (own.isEmpty) continue;
    final usable = own.where((tool) => tool.isEnabled && tool.isAvailable);
    final name = {'name': toolset.id};
    lines.add(
      usable.isNotEmpty
          ? call.say('{name}: {tools}', {
              ...name,
              'tools': usable.map((tool) => tool.descriptor.name).join(', '),
            })
          : own.any((tool) => tool.isEnabled)
          ? call.say('{name}: not available', name)
          : call.say('{name}: off', name),
    );
  }
  return CommandReply(
    lines.isEmpty ? call.say('There are no tools.') : lines.join('\n'),
  );
}

Future<CommandOutcome> _skills(CommandCall call) async {
  final skills = call.kernel.skills;
  final agentId = call.agent.id;
  final name = call.rest;
  if (call.verb.isEmpty || call.verb == 'list') {
    final lines = [
      for (final skill in skills.installed(agentId))
        if (skill.isEnabled && skill.unavailableReason == null)
          '/${skill.name}: ${shorten(oneLine(skill.description), 100)}',
    ];
    return CommandReply(
      lines.isEmpty ? call.say('No skills are turned on.') : lines.join('\n'),
    );
  }
  if (name.isEmpty ||
      !const {
        'search',
        'install',
        'enable',
        'disable',
        'remove',
      }.contains(call.verb)) {
    return commandError(
      call.say(
        'Use /skills, /skills search <text>, or install, enable, disable or '
        'remove with a name.',
      ),
    );
  }
  if (call.refusalUnlessOwner case final refusal?) return refusal;
  final isKnown = skills.installed(agentId).any((skill) => skill.name == name);
  if (!isKnown && !const {'search', 'install'}.contains(call.verb)) {
    return commandError(
      call.say('There is no skill “{name}”.', {'name': name}),
    );
  }
  switch (call.verb) {
    case 'search':
      final found = await skills.search(name, limit: 10);
      return CommandReply(
        found.isEmpty
            ? call.say('Nothing found')
            : [
                for (final skill in found)
                  '${skill.reference}: '
                      '${shorten(oneLine(skill.description), 100)}',
                '',
                call.say('Install one with /skills install <name>.'),
              ].join('\n'),
      );
    case 'install':
      final skill = await skills.install(agentId, name);
      return CommandReply(
        skill.isEnabled
            ? call.say('Installed: {name}', {'name': skill.name})
            : call.say(
                'Installed: {name}. It is turned off, because the check found '
                'something you should look at in the app.',
                {'name': skill.name},
              ),
      );
    case 'remove':
      await skills.remove(agentId, name);
      return CommandReply(call.say('Removed: {name}', {'name': name}));
    case final verb:
      await skills.setEnabled(agentId, name, enabled: verb == 'enable');
      return CommandReply(
        verb == 'enable'
            ? call.say('Turned on: {name}', {'name': name})
            : call.say('Turned off: {name}', {'name': name}),
      );
  }
}

Future<CommandOutcome> _memory(CommandCall call) async {
  final memory = call.kernel.memory;
  String block(String title, AgentDocument document) {
    final entries = memory.entries(call.agent.id, document);
    return [
      title,
      call.say('{used} of {all} characters', {
        'used': memorySize(entries),
        'all': memory.limitOf(document),
      }),
      if (entries.isEmpty) call.say('Nothing yet'),
      for (final entry in entries) '- $entry',
    ].join('\n');
  }

  return CommandReply(
    [
      block(call.say('Notes'), AgentDocument.memory),
      block(call.say('About you'), AgentDocument.user),
    ].join('\n\n'),
  );
}

Future<CommandOutcome> _cron(CommandCall call) async {
  final cron = call.kernel.cron;
  final jobs = cron.jobs(agentId: call.agent.id);
  if (call.verb.isEmpty || call.verb == 'list') {
    return CommandReply(
      jobs.isEmpty
          ? call.say('There are no routines.')
          : [for (final job in jobs) _describe(call, job)].join('\n'),
    );
  }
  if (!const {'pause', 'resume', 'run', 'stop', 'remove'}.contains(call.verb)) {
    return commandError(
      call.say('Use /cron, or pause, resume, run, stop or remove with an id.'),
    );
  }
  final job = jobs
      .where((job) => job.id == call.rest || job.name == call.rest)
      .firstOrNull;
  if (job == null) {
    return commandError(
      call.say('There is no routine “{name}”.', {'name': call.rest}),
    );
  }
  switch (call.verb) {
    case 'run':
      await cron.trigger(job.id, requestId: randomHex(8), by: call.by);
      return CommandReply(call.say('Started: {name}', {'name': job.name}));
    case 'stop':
      return CommandReply(
        await cron.cancel(job.id)
            ? call.say('Stopped: {name}', {'name': job.name})
            : call.say('Not running: {name}', {'name': job.name}),
      );
    case 'remove':
      await cron.delete(job.id);
      return CommandReply(call.say('Deleted: {name}', {'name': job.name}));
    case final verb:
      final saved = await cron.save(
        job.copyWith(
          state: verb == 'pause' ? CronJobState.paused : CronJobState.active,
        ),
        by: call.by,
      );
      return CommandReply(_describe(call, saved));
  }
}

String _describe(CommandCall call, CronJob job) {
  final say = call.say;
  final zone = call.kernel.host.status.timeZone;
  final next = job.nextRunAt;
  return [
    '${job.id}  ${job.name}',
    describeSchedule(
      job.schedule,
      say,
      phoneZone: zone,
      nameOf: (id) => call.kernel.cron.find(id)?.name,
    ),
    ?switch (job.state) {
      CronJobState.active => null,
      CronJobState.paused => say('Paused'),
      CronJobState.completed => say('Finished'),
    },
    if (next != null)
      say('Next: {time}', {
        'time': say.moment(wallClock(next, zoneOrUtc(zone))),
      }),
    if (job.lastStatus == CronResult.failed) say('The last run failed.'),
  ].join('\n    ');
}

Future<CommandOutcome> _loop(CommandCall call) async {
  var text = call.arguments;
  final times = RegExp(r'\s--times\s+(\d{1,4})\b').firstMatch(text);
  if (times != null) text = text.replaceFirst(times[0]!, '').trim();
  final match = RegExp(
    r'^(?:every\s+)?((?:\d+\s?[a-z]+)+)\s+([\s\S]+)$',
    caseSensitive: false,
  ).firstMatch(text);
  final interval = match == null ? null : parseDuration(match[1]!);
  if (interval == null) {
    return commandError(
      call.say('Use /loop <interval> <task>, such as /loop 30m …'),
    );
  }
  final job = await call.kernel.cron.create(
    CronDraft(
      agentId: call.agent.id,
      prompt: match![2]!,
      schedule: RunEvery(interval),
      repeatLimit: times == null ? null : int.parse(times[1]!),
      deliver: chatOf(call.session),
      originSessionId: call.session.id,
    ),
    by: call.by,
  );
  return CommandReply(
    [
      describeSchedule(job.schedule, call.say),
      call.say('Stop it with {command}', {'command': '/cron remove ${job.id}'}),
    ].join('\n'),
  );
}
