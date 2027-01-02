import 'package:fc_channels/fc_channels.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../discord/support.dart';
import 'fake_slack.dart';

/// A phone on the fake Slack. U7 is the owner, and C1 is an added channel.
Future<(TestRuntime, FakeSlack, FakeSocket)> phoneWithSlack() async {
  final slack = await startSlack();
  final phone = await TestRuntime.open(tearDown: addTearDown);
  final http = ServiceClient();
  final hub = LocalChannelHub(
    phone.runtime,
    kinds: [slack.channel],
    http: http,
    partsWindow: const Duration(milliseconds: 5),
  );
  addTearDown(http.close);
  addTearDown(hub.close);
  phone.runtime.attachChannels(hub);
  await hub.start();
  await hub.configure(
    'slack',
    settings: {
      'owners': ['U7'],
      'groups': {
        'C1': {'enabled': true},
      },
    },
    secrets: {'bot_token': botToken, 'app_token': appToken},
  );
  await phone.until(() => hub.canSend('slack'));
  return (phone, slack, await slack.socket());
}

/// A time of Slack from just now: older messages are not answered.
String ts(int number) =>
    '${DateTime.now().millisecondsSinceEpoch ~/ 1000}.${'$number'.padLeft(6, '0')}';

String asked(TestRuntime phone) => phone.model.requests.last.messages.last.parts
    .whereType<TextPart>()
    .map((part) => part.text)
    .join('\n');
