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
import '../../tools/policy/command_floor.dart';
import '../../tools/terminal/shell_access.dart';
import '../../tools/terminal/terminal_output.dart';
import '../shared/text.dart';
import 'model_commands.dart';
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
    _agent,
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
    _shell,
  ),
];

Future<CommandOutcome> _agent(CommandCall call) async {
  final kernel = call.kernel;
  final session = call.session;
  if (call.arguments.isEmpty) {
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
  final agent = agentNamed(kernel, call.arguments);
  if (agent == null) {
    return commandError(
      call.say('There is no agent called {name}.', {
        'name': shorten(call.arguments, 40),
      }),
    );
  }
  if (agent.id == call.agent.id) {
    return CommandReply(
      call.say('{name} already answers here.', {'name': agent.name}),
    );
  }
  final channel = kernel.channels?.channels
      .where((channel) => channel.id == session.source)
      .firstOrNull;
  if (channel != null && session.chatId != null) {
    await kernel.config.patch({
      'channels': {
        channel.id: {'agent': agent.isDefault ? null : agent.id},
      },
    });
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
  return CommandReply(
    [
      if (found.isEmpty) say('Nothing looks wrong.') else ...found,
      'FlutterClaw ${kernel.identity.version}',
    ].join('\n'),
  );
}

const Duration _shellTime = Duration(minutes: 1);
const int _shellReply = 3000;

/// The owner wrote the command, so nobody is asked again. What the user has
/// forbidden, and what no mode allows, stays refused.
Future<CommandOutcome> _shell(CommandCall call) async {
  final kernel = call.kernel;
  final say = call.say;
  final command = call.arguments;
  final terminal = kernel.tools
      .toolsOf(call.agent.id, by: call.by)
      .where((tool) => tool.descriptor.name == 'terminal')
      .firstOrNull;
  if (terminal == null || !hasShell(kernel)) {
    return commandError(say('There is no Linux sandbox on this phone.'));
  }
  if (!terminal.isEnabled) {
    return commandError(
      say('Commands are turned off for {name}.', {'name': call.agent.name}),
    );
  }
  if (command.isEmpty) {
    return commandError(say('Write the command after /sh.'));
  }
  if (commandRefusal(kernel, command) case final refusal?) {
    return commandError(refusal);
  }
  final lease = await kernel.host.leases.acquire(WorkKind.toolProcess);
  final stop = CancelToken();
  unawaited(lease.expired.then((_) => stop.cancel()));
  try {
    final result = await shellOf(kernel).run(
      ShellCommand(
        owner: ShellOwner.agent(call.agent.id),
        command: command,
        workspace: call.session.workspace ?? call.agent.workspace,
        environment: quietEnvironment,
        timeout: _shellTime,
      ),
      cancel: stop,
    );
    var output = plainOutput(result.output).trimRight();
    if (output.length > _shellReply) {
      output = '…${output.substring(output.length - _shellReply)}';
    }
    return CommandReply(
      [
        if (output.isEmpty) say('No output.') else '````\n$output\n````',
        if (result.exitCode == 124)
          say('Stopped after one minute.')
        else if (result.exitCode != 0)
          say('Exit code {code}', {'code': result.exitCode}),
      ].join('\n'),
      isError: result.exitCode != 0,
    );
  } finally {
    stop.dispose();
    await lease.release();
  }
}
