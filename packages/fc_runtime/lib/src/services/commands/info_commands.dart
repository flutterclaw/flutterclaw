import 'package:fc_core/fc_core.dart';

import '../../api/catalog.dart';
import '../../api/interaction.dart';
import '../../api/model_trouble.dart';
import '../../api/principal.dart';
import '../../api/session.dart';
import '../../kernel/ports.dart';
import '../shared/text.dart';
import 'answering_agent.dart';
import 'context_command.dart';
import 'device_commands.dart';
import 'model_commands.dart';
import 'slash_command.dart';

/// Commands that show something, and the answers to open questions.
List<SlashCommand> infoCommands(Phrases say) => [
  SlashCommand(
    CommandInfo(
      name: 'status',
      description: say('Show the model, and what is running'),
      category: 'Info',
    ),
    _status,
  ),
  SlashCommand(
    CommandInfo(
      name: 'usage',
      description: say('Show tokens and cost of this chat and this month'),
      category: 'Info',
    ),
    _usage,
  ),
  SlashCommand(
    CommandInfo(
      name: 'context',
      description: say(
        'Show how much of this chat the model can still take in',
      ),
      category: 'Info',
      aliases: ['ctx'],
    ),
    (call) async => CommandReply(contextParts(call)),
  ),
  SlashCommand(
    CommandInfo(
      name: 'agents',
      description: say(
        'Show which chats and helpers are at work, or change the agent',
      ),
      arguments: say('[name]'),
      category: 'Info',
      aliases: ['tasks'],
      needsOwner: true,
      isForMessengerOwner: true,
    ),
    _agents,
  ),
  SlashCommand(
    CommandInfo(
      name: 'profile',
      description: say('Show the agent of this chat'),
      category: 'Info',
    ),
    (call) async => CommandReply('${call.agent.name} (${call.agent.id})'),
  ),
  SlashCommand(
    CommandInfo(
      name: 'whoami',
      description: say('Show what you may do here'),
      category: 'Info',
    ),
    (call) async => CommandReply(
      call.by.canAdminister
          ? call.say('You are the owner. All commands work.')
          : isOwnerInMessenger(call.by)
          ? call.say(
              'You are the owner. /help shows the commands for this chat. The '
              'others work only in the FlutterClaw app.',
            )
          : call.say(
              'You are not the owner. Commands that change settings do not '
              'work.',
            ),
    ),
  ),
  SlashCommand(
    CommandInfo(
      name: 'version',
      description: say('Show the version of FlutterClaw'),
      category: 'Info',
      aliases: ['v'],
    ),
    (call) async => CommandReply('FlutterClaw ${call.kernel.identity.version}'),
  ),
  SlashCommand(
    CommandInfo(
      name: 'approve',
      description: say('Allow what the agent asks for'),
      arguments: '[session | always]',
    ),
    _approve,
  ),
  SlashCommand(
    CommandInfo(
      name: 'deny',
      description: say('Don’t allow what the agent asks for'),
    ),
    (call) => _answer(call, ApprovalChoice.deny),
  ),
];

Future<CommandOutcome> _status(CommandCall call) async {
  final session = call.session;
  final kernel = call.kernel;
  final say = call.say;
  final snapshot = kernel.sessions.snapshot(session.id, messageLimit: 0);
  final waiting = snapshot.pending.length - (snapshot.live == null ? 0 : 1);
  final model = modelOf(call);
  final problem = kernel.models.providers
      .where((provider) => provider.id == model?.provider)
      .firstOrNull
      ?.problem;
  return CommandReply(
    [
      ?session.title,
      say('Agent: {name}', {'name': call.agent.name}),
      modelLine(call, model),
      if (problem != null) modelTrouble(problem, say),
      if (effortOf(call) case final effort?) effortLine(call, effort),
      contextLine(call),
      say('Messages: {count}', {'count': session.messageCount}),
      if (snapshot.live case final live?)
        say('Working for: {length}', {
          'length': say.length(kernel.now.difference(live.startedAt)),
        })
      else
        say('Nothing is running.'),
      if (waiting > 0)
        snapshot.queueHeld
            ? say('In the queue: {count}. Continue with /queue resume.', {
                'count': waiting,
              })
            : say('In the queue: {count}', {'count': waiting}),
      if (snapshot.prompts.isNotEmpty) say('Waiting for your answer'),
    ].join('\n'),
  );
}

Future<CommandOutcome> _usage(CommandCall call) async {
  final say = call.say;
  final session = call.session;
  final usage = session.usage;
  final lines = [
    say('This chat'),
    say('Tokens read: {count}', {'count': usage.contextTokens}),
    if (usage.cacheRead > 0)
      say('From the cache: {percent}%', {
        'percent': (usage.cacheRead * 100 / usage.contextTokens).round(),
      }),
    say('Tokens written: {count}', {'count': usage.output}),
    say('Requests: {count}', {'count': usage.calls}),
    ?_cost(session.costUsd, say),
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
    lines.addAll([
      '',
      say('Last 30 days, all agents'),
      say('Tokens: {count}', {'count': tokens}),
      ?_cost(cost, say),
    ]);
  }
  return CommandReply(lines.join('\n'));
}

String? _cost(double? usd, Phrases say) => usd == null
    ? null
    : say('Cost: about {amount}', {
        'amount': '\$${usd.toStringAsFixed(usd < 1 ? 4 : 2)}',
      });

Future<CommandOutcome> _agents(CommandCall call) async {
  if (call.arguments.isNotEmpty) {
    // Also `/agents switch Maria`.
    return chooseAgent(
      call,
      name: call.verb == 'switch' && call.rest.isNotEmpty ? call.rest : null,
    );
  }
  final kernel = call.kernel;
  final lines = <String>[
    for (final session in kernel.sessions.active)
      if (session.source != SessionSource.subagent) _workLine(call, session),
    for (final helper in kernel.subagents.of(call.session.id).take(10))
      _helperLine(call, helper),
  ];
  return CommandReply(
    lines.isEmpty ? call.say('Nothing is running.') : lines.join('\n'),
  );
}

String _workLine(CommandCall call, SessionRecord session) {
  final values = {
    'title': shorten(oneLine(session.title ?? session.preview), 80),
    'agent': call.kernel.agents.find(session.agentId)?.name ?? session.agentId,
  };
  return session.isRunning
      ? call.say('{agent} works: {title}', values)
      : call.say('{agent} waits: {title}', values);
}

String _helperLine(CommandCall call, SubagentHandle helper) {
  final goal = {'goal': shorten(oneLine(helper.goal), 80)};
  return switch (helper.status) {
    'running' => call.say('A helper works: {goal}', goal),
    'queued' => call.say('A helper waits: {goal}', goal),
    'completed' => call.say('A helper is done: {goal}', goal),
    _ => call.say('A helper has stopped: {goal}', goal),
  };
}

Future<CommandOutcome> _approve(CommandCall call) async {
  final choice = switch (call.verb) {
    '' || 'once' => ApprovalChoice.once,
    'session' => ApprovalChoice.session,
    'always' => ApprovalChoice.always,
    _ => null,
  };
  return choice == null
      ? commandError(
          call.say('Use /approve, /approve session or /approve always.'),
        )
      : _answer(call, choice);
}

Future<CommandOutcome> _answer(CommandCall call, ApprovalChoice choice) async {
  final open = call.kernel.interactions
      .open(sessionId: call.session.id)
      .whereType<ApprovalPrompt>()
      .toList();
  if (open.isEmpty) {
    return commandError(call.say('Nothing waits for your answer.'));
  }
  if (open.length > 1 && choice != ApprovalChoice.deny) {
    // Which one the user has seen last is not known.
    return commandError(
      call.say('Several actions wait for your answer. Answer them one by one.'),
    );
  }
  if (choice != ApprovalChoice.deny && !open.single.choices.contains(choice)) {
    return commandError(call.say('This can only be allowed once.'));
  }
  if (choice != ApprovalChoice.deny &&
      call.by.surface == Surface.directMessage &&
      (open.single.typedCode != null ||
          open.single.goesOnInApp ||
          open.single.isDecidedOnPhone)) {
    return commandError(call.say('This can only be allowed in the app.'));
  }
  for (final prompt in open) {
    await call.kernel.interactions.approve(prompt.id, choice, by: call.by);
  }
  return CommandReply(
    choice == ApprovalChoice.deny
        ? call.say('Not allowed: {action}', {
            'action': open
                .map((prompt) => shorten(prompt.action, 80))
                .join(', '),
          })
        : call.say('Allowed: {action}', {
            'action': shorten(open.single.action, 80),
          }),
  );
}
