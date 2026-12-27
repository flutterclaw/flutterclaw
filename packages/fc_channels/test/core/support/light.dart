import 'package:fc_channels/fc_channels.dart';
import 'package:fc_channels/testing.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';

import 'bench.dart';

/// A tool that needs an approval.
const HostTool lightTool = HostTool(
  descriptor: ToolDescriptor(
    name: 'flash',
    description: 'Turns the light on.',
    parameters: {'type': 'object', 'properties': <String, Object?>{}},
    risk: ToolRisk.control,
    toolset: 'device',
  ),
);

/// A bench whose agent can call [lightTool], and that listens in the group `g`.
Future<Bench> openWithLight({
  bool hasButtons = true,
  Clock clock = const SystemClock(),
}) => Bench.open(
  clock: clock,
  channel: FakeChannel(traits: ChannelTraits(hasButtons: hasButtons)),
  host: FakeHost(tools: [lightTool]),
  rules: {
    'groups': {
      'g': {'enabled': true},
    },
  },
);
