import '../../api/catalog.dart';
import '../../api/interaction.dart';
import '../../api/session.dart';
import '../shared/text.dart';
import 'model_commands.dart';
import 'slash_command.dart';

/// Commands that show something, and the answers to open questions.
final List<SlashCommand> infoCommands = [
  const SlashCommand(
    CommandInfo(
      name: 'status',
      description: 'Show model, context and what is running',
      category: 'Info',
    ),
    _status,
  ),
  const SlashCommand(
    CommandInfo(
      name: 'usage',
      description: 'Show tokens and cost of this conversation and this month',
      category: 'Info',
    ),
    _usage,
  ),
  SlashCommand(
    const CommandInfo(
      name: 'context',
      description: 'Show how full the context window is',
      category: 'Info',
      aliases: ['ctx'],
    ),
    (call) async => CommandReply('Context: ${contextLine(call)}'),
  ),
  const SlashCommand(
    CommandInfo(
      name: 'agents',
      description: 'Show conversations and helpers at work',
      category: 'Info',
      aliases: ['tasks'],
      needsOwner: true,
    ),
    _agents,
  ),
  SlashCommand(
    const CommandInfo(
      name: 'profile',
      description: 'Show the agent of this conversation',
      category: 'Info',
    ),
    (call) async => CommandReply('${call.agent.name} (${call.agent.id})'),
  ),
  SlashCommand(
    const CommandInfo(
      name: 'whoami',
      description: 'Show what you may do here',
      category: 'Info',
    ),
    (call) async => CommandReply(
      call.by.canAdminister
          ? 'You are the owner: all commands work.'
          : 'You are a contact: commands that change settings do not work.',
    ),
  ),
  SlashCommand(
    const CommandInfo(
      name: 'version',
      description: 'Show the version of FlutterClaw',
      category: 'Info',
      aliases: ['v'],
    ),
    (call) async => CommandReply('FlutterClaw ${call.kernel.identity.version}'),
  ),
  const SlashCommand(
    CommandInfo(
      name: 'approve',
      description: 'Allow the action the assistant asks about',
      arguments: '[session | always]',
    ),
    _approve,
  ),
  SlashCommand(
    const CommandInfo(
      name: 'deny',
      description: 'Refuse the action the assistant asks about',
    ),
    (call) => _answer(call, ApprovalChoice.deny),
  ),
];

Future<CommandOutcome> _status(CommandCall call) async {
  final session = call.session;
  final kernel = call.kernel;
  final snapshot = kernel.sessions.snapshot(session.id, messageLimit: 0);
  final model = modelOf(call);
  final problem = kernel.models.providers
      .where((provider) => provider.id == model?.provider)
      .firstOrNull
      ?.problem;
  return CommandReply(
    [
      ?session.title,
      'Agent: ${call.agent.name}',
      'Model: ${model ?? 'none'}'
          '${problem == null ? '' : ' (${problem.message})'}',
      if (effortOf(call) case final effort?) 'Reasoning: ${effort.name}',
      'Context: ${contextLine(call)}',
      'Messages: ${session.messageCount}',
      if (snapshot.live case final live?)
        'Working for ${_duration(kernel.now.difference(live.startedAt))}'
      else
        'Idle',
      if (snapshot.pending.length > (snapshot.live == null ? 0 : 1))
        'Queue: ${snapshot.pending.length - (snapshot.live == null ? 0 : 1)}'
            '${snapshot.queueHeld ? ' (paused, continue with /queue resume)' : ''}',
      if (snapshot.prompts.isNotEmpty) 'Waiting for your answer',
    ].join('\n'),
  );
}

String _duration(Duration duration) => duration.inMinutes < 1
    ? '${duration.inSeconds} s'
    : duration.inHours < 1
    ? '${duration.inMinutes} min'
    : '${duration.inHours} h ${duration.inMinutes % 60} min';

Future<CommandOutcome> _usage(CommandCall call) async {
  final session = call.session;
  final usage = session.usage;
  final lines = [
    'This conversation: ${grouped(usage.contextTokens)} tokens read, '
        '${grouped(usage.output)} written, ${usage.calls} calls'
        '${_cost(session.costUsd)}',
    if (usage.cacheRead > 0)
      'From the cache: ${(usage.cacheRead * 100 / usage.contextTokens).round()}%',
  ];
  if (call.by.canAdminister) {
    final rows = call.kernel.usage.daily(
      since: call.kernel.now.subtract(const Duration(days: 30)),
    );
    var tokens = 0;
    double? cost;
    for (final row in rows) {
      tokens += row.usage.total;
      if (row.costUsd case final value?) cost = (cost ?? 0) + value;
    }
    lines.add(
      'Last 30 days, all agents: ${grouped(tokens)} tokens${_cost(cost)}',
    );
  }
  return CommandReply(lines.join('\n'));
}

String _cost(double? usd) =>
    usd == null ? '' : ', about \$${usd.toStringAsFixed(usd < 1 ? 4 : 2)}';

Future<CommandOutcome> _agents(CommandCall call) async {
  final kernel = call.kernel;
  final lines = <String>[
    for (final session in kernel.sessions.active)
      if (session.source != SessionSource.subagent)
        '${session.isRunning ? 'Working' : 'Waiting'}: '
            '${shorten(oneLine(session.title ?? session.preview), 80)}'
            ' (${kernel.agents.find(session.agentId)?.name ?? session.agentId})',
    for (final helper in kernel.subagents.of(call.session.id).take(10))
      'Helper ${helper.id}: ${helper.status}, '
          '${shorten(oneLine(helper.goal), 80)}',
  ];
  return CommandReply(lines.isEmpty ? 'Nothing is running.' : lines.join('\n'));
}

Future<CommandOutcome> _approve(CommandCall call) async {
  final choice = switch (call.verb) {
    '' || 'once' => ApprovalChoice.once,
    'session' => ApprovalChoice.session,
    'always' => ApprovalChoice.always,
    _ => null,
  };
  return choice == null
      ? commandError('Use /approve, /approve session or /approve always.')
      : _answer(call, choice);
}

Future<CommandOutcome> _answer(CommandCall call, ApprovalChoice choice) async {
  final open = call.kernel.interactions
      .open(sessionId: call.session.id)
      .whereType<ApprovalPrompt>()
      .toList();
  if (open.isEmpty) return commandError('Nothing waits for an approval.');
  if (open.length > 1 && choice != ApprovalChoice.deny) {
    // Which one the user has seen last is not known.
    return commandError(
      '${open.length} actions wait for an approval. Answer them one by one in '
      'the chat.',
    );
  }
  if (choice != ApprovalChoice.deny && !open.single.choices.contains(choice)) {
    return commandError('This action can only be allowed once.');
  }
  for (final prompt in open) {
    await call.kernel.interactions.approve(prompt.id, choice, by: call.by);
  }
  return CommandReply(
    choice == ApprovalChoice.deny
        ? 'Refused: ${open.map((prompt) => shorten(prompt.action, 80)).join(', ')}'
        : 'Allowed: ${shorten(open.single.action, 80)}',
  );
}
