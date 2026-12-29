import 'dart:async';

import 'package:fc_core/fc_core.dart';

import '../../api/catalog.dart';
import '../../api/channel.dart';
import '../../api/cron.dart';
import '../../api/host.dart';
import '../../api/mcp_server.dart';
import '../../api/model_trouble.dart';
import '../../api/session.dart';
import '../../tools/agent/agent_reference.dart';
import '../../tools/terminal/shell_access.dart';
import '../shared/text.dart';
import 'answering_agent.dart';
import 'model_commands.dart';
import 'sandbox_command.dart';
import 'slash_command.dart';

/// Commands about the phone and who answers on it. All are for the owner,
/// also in their direct chat of a messenger.
List<SlashCommand> deviceCommands(Phrases say) => [
  SlashCommand(
    CommandInfo(
      name: 'agent',
      description: say('Show or change which agent answers here'),
      arguments: say('[name]'),
      category: 'Configuration',
      needsOwner: true,
      isForMessengerOwner: true,
    ),
    chooseAgent,
  ),
  SlashCommand(
    CommandInfo(
      name: 'doctor',
      description: say('Check what is not working'),
      category: 'Info',
      needsOwner: true,
      isForMessengerOwner: true,
    ),
    _doctor,
  ),
  SlashCommand(
    CommandInfo(
      name: 'sh',
      description: say('Run a command in the Linux sandbox'),
      arguments: say('<command>'),
      category: 'Tools & Skills',
      needsOwner: true,
      isForMessengerOwner: true,
    ),
    runInSandbox,
  ),
];

/// Shows the agents, or lets the one that is named answer here.
Future<CommandOutcome> chooseAgent(CommandCall call, {String? name}) async {
  final wanted = name ?? call.arguments;
  final kernel = call.kernel;
  final session = call.session;
  if (wanted.isEmpty) {
    return CommandReply(
      [
        call.say('Agent: {name}', {'name': call.agent.name}),
        for (final agent in kernel.agents.all)
          if (agent.id != call.agent.id) '${agent.emoji} ${agent.name}'.trim(),
        if (kernel.agents.all.length > 1)
          call.say('Change it with /agent and the name.'),
      ].join('\n'),
    );
  }
  final agent = agentNamed(kernel, wanted);
  if (agent == null) {
    return commandError(
      call.say('There is no agent called {name}.', {
        'name': shorten(wanted, 40),
      }),
    );
  }
  if (agent.id == call.agent.id) {
    return CommandReply(
      call.say('{name} already answers here.', {'name': agent.name}),
    );
  }
  if (messengerOf(kernel, session) case final channel?) {
    await letAnswerIn(kernel, channel, agent);
    return CommandReply(
      call.say(
        '{name} now answers on {channel}. Write your next message to it.',
        {'name': agent.name, 'channel': channel.name},
      ),
    );
  }
  final created = await kernel.sessions.create(
    NewSession(
      requestId: 'command-${randomHex(8)}',
      agentId: agent.id,
      source: SessionSource.ofChatBeside(session.source),
    ),
    by: call.by,
  );
  return CommandSession(
    created.id,
    text: call.say('A new chat with {name}.', {'name': agent.name}),
  );
}

Future<CommandOutcome> _doctor(CommandCall call) async {
  final kernel = call.kernel;
  final say = call.say;
  final model = modelOf(call);
  final found = <String>[
    if (model == null) say('No model is chosen. Connect an account.'),
    for (final provider in kernel.models.providers)
      if (provider.problem case final problem?
          when provider.isConfigured || provider.id == model?.provider)
        '${provider.name}: ${modelTrouble(problem, say)}',
    for (final channel in kernel.channels?.channels ?? const <ChannelView>[])
      if (channel.needsOwner)
        '${channel.name}: ${channel.detail ?? say('Open it in the app.')}'
      else if (channel.isEnabled && channel.state != 'connected')
        say('{name} is not connected right now.', {'name': channel.name}),
    for (final server in kernel.mcp.servers)
      if (server.isEnabled)
        ?switch (server.state) {
          McpConnectionState.failed => say(
            'The server {name} cannot be reached.',
            {'name': server.name},
          ),
          McpConnectionState.needsLogin => say(
            'The server {name} needs you to sign in.',
            {'name': server.name},
          ),
          McpConnectionState.needsConsent => say(
            'The server {name} waits until you allow its program in the app.',
            {'name': server.name},
          ),
          McpConnectionState.needsLinux => say(
            'The server {name} needs Linux, which is not installed.',
            {'name': server.name},
          ),
          _ => null,
        },
    for (final job in kernel.cron.jobs())
      if (job.state == CronJobState.active && job.lastError != null)
        say('The routine “{name}” failed the last time.', {'name': job.name}),
  ];
  final unsent = kernel.deliveries.open
      .where(
        (delivery) =>
            delivery.status == DeliveryStatus.failed ||
            delivery.status == DeliveryStatus.unknown,
      )
      .length;
  if (unsent > 0) {
    found.add(say('Messages that were not sent: {count}', {'count': unsent}));
  }
  final linux = await _linux(call);
  if (linux.isBroken) found.add(linux.text);
  return CommandReply(
    [
      if (found.isEmpty) say('Nothing looks wrong.') else ...found,
      if (!linux.isBroken) linux.text,
      'FlutterClaw ${kernel.identity.version}',
    ].join('\n'),
  );
}

/// Whether commands can run, found out by running one.
Future<({String text, bool isBroken})> _linux(CommandCall call) async {
  final say = call.say;
  final shell = call.kernel.host.shell;
  if (shell == null) {
    return (text: say('There is no Linux on this device.'), isBroken: false);
  }
  if (!shell.isReady) {
    return (text: say('Linux is not installed.'), isBroken: false);
  }
  final broken = (
    text: say('Linux is installed but does not answer.'),
    isBroken: true,
  );
  final cancel = CancelToken();
  try {
    final result = await shell.run(
      ShellCommand(
        owner: ShellOwner.agent(call.agent.id),
        command: 'true',
        environment: quietEnvironment,
        timeout: _linuxPatience,
      ),
      cancel: cancel,
    );
    return result.exitCode == 0
        ? (text: say('Linux works.'), isBroken: false)
        : broken;
  } on Exception {
    return broken;
  } finally {
    cancel.dispose();
  }
}

/// It may have to start first.
const Duration _linuxPatience = Duration(seconds: 30);
