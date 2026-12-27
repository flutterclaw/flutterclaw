import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'catalog_session_counts.dart';

/// The answer of `health`, also part of the greeting of an operator.
JsonMap healthView(ClawRuntime runtime, {required DateTime now}) {
  final channels = runtime.channels?.channels ?? const <ChannelView>[];
  final fallback = runtime.agents.defaultAgent.id;
  final sessions = {
    for (final agent in runtime.agents.all)
      agent.id: {
        'path': '',
        'count': sessionCount(runtime, agentId: agent.id),
        'recent': <Object?>[],
      },
  };
  return {
    'ok': true,
    'ts': now.millisecondsSinceEpoch,
    'durationMs': 0,
    'channels': {
      for (final channel in channels)
        channel.id: {
          'configured': channel.isConfigured,
          'running': channel.isEnabled && channel.isConfigured,
          'linked': channel.accountName != null,
        },
    },
    'channelOrder': [for (final channel in channels) channel.id],
    'channelLabels': {for (final channel in channels) channel.id: channel.name},
    'heartbeatSeconds': 0,
    'defaultAgentId': fallback,
    'agents': [
      for (final agent in runtime.agents.all)
        {
          'agentId': agent.id,
          'name': agent.name,
          'isDefault': agent.id == fallback,
          'heartbeat': heartbeatOff(),
          'sessions': sessions[agent.id],
        },
    ],
    'sessions':
        sessions[fallback] ?? {'path': '', 'count': 0, 'recent': <Object?>[]},
  };
}

/// The phone runs no heartbeat turns: it does not wake to talk to itself.
JsonMap heartbeatOff() => {
  'enabled': false,
  'every': 'disabled',
  'everyMs': null,
  'prompt': '',
  'target': 'none',
  'ackMaxChars': 300,
};
