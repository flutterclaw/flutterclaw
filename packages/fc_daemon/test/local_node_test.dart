import 'dart:async';
import 'dart:io';

import 'package:fc_channels/testing.dart';
import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

void main() {
  late Directory home;

  setUp(() => home = Directory.systemTemp.createTempSync('fc_node_'));
  tearDown(() => home.deleteSync(recursive: true));

  Future<LocalNode> start(
    FakeChannel telegram, {
    FakeHost? host,
    ScriptedModel? model,
  }) async {
    final node = await LocalNode.start(
      NodeOptions(home: '${home.path}/data', version: '2.0.0'),
      host: host ?? FakeHost(),
      configure: {
        'gateway': {'enabled': false},
      },
      llm: ({required providers, required credentials, required environment}) =>
          model ?? ScriptedModel(),
      channelKinds: [telegram],
    );
    addTearDown(node.close);
    return node;
  }

  test('answers in a channel, before and after a restart', () async {
    final telegram = FakeChannel();
    final host = FakeHost();
    var node = await start(
      telegram,
      host: host,
      model: ScriptedModel()..says('Hello Ana.'),
    );
    await node.runtime.models.connect('fake', apiKey: 'key');
    await node.channels.configure(
      'telegram',
      settings: {
        'owners': ['ana'],
      },
      secrets: {'token': 'good'},
    );
    await telegram.connected;
    await telegram.receive('Hello');
    await _until(() => telegram.sent.isNotEmpty);
    expect(telegram.sent.single.text, 'Hello Ana.');

    await node.close();
    expect(telegram.isRunning, isFalse);

    node = await start(
      telegram,
      host: host,
      model: ScriptedModel()..says('Hello again.'),
    );
    await _until(() => telegram.isRunning);
    await telegram.receive('Hello', id: 'later');
    await _until(() => telegram.sent.length == 2);
    expect(telegram.sent.last.text, 'Hello again.');
  });

  test('hangs up while the app is frozen', () async {
    final telegram = FakeChannel();
    final node = await start(telegram);
    await node.channels.configure('telegram', secrets: {'token': 'good'});
    await telegram.connected;

    await node.suspend();
    expect(telegram.isRunning, isFalse);
    expect(node.channels.channels.single.state, isNot('connected'));

    await node.resume();
    await _until(() => telegram.isRunning);
  });

  test('leaves nothing open when it cannot start', () async {
    await expectLater(
      LocalNode.start(
        NodeOptions(home: '${home.path}/data', version: '2.0.0'),
        host: FakeHost(),
        channelKinds: [
          FakeChannel(),
          FakeChannel()..openError = StateError('x'),
        ],
        configure: {
          'gateway': {'port': 'no number'},
        },
      ),
      throwsA(isA<RuntimeRefusal>()),
    );
    // The lock and the databases are free again.
    await start(FakeChannel());
  });
}

Future<void> _until(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail('Waited too long');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}
