import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:fc_core/fc_core.dart';
import 'package:fc_daemon/src/isolate/node_isolate.dart';
import 'package:fc_daemon/src/isolate/remote.dart';
import 'package:fc_daemon/src/local_node.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:logging/logging.dart';
import 'package:test/test.dart';

/// Runs in the isolate of the agent.
LlmBackend _model({
  required ProviderDirectory providers,
  required CredentialStore credentials,
  required LlmEnvironment environment,
}) => ScriptedModel()
  ..calls('flashlight', {'on': true})
  ..says('There is light.');

LlmBackend _broken({
  required ProviderDirectory providers,
  required CredentialStore credentials,
  required LlmEnvironment environment,
}) => throw const FileSystemException('The disk is full');

void main() {
  late Directory home;

  setUp(() => home = Directory.systemTemp.createTempSync('fc_daemon_'));
  tearDown(() => home.deleteSync(recursive: true));

  FakeHost phone() => FakeHost(
    tools: const [
      HostTool(
        descriptor: ToolDescriptor(
          name: 'flashlight',
          description: 'Turns the light on and off.',
          parameters: {'type': 'object'},
          toolset: 'device',
          risk: ToolRisk.read,
        ),
      ),
    ],
  );

  Future<NodeIsolate> start(FakeHost host, {LlmBackendFactory? llm}) async {
    final node = await NodeIsolate.start(
      NodeOptions(home: '${home.path}/data', version: '2.0.0'),
      host: host,
      llm: llm ?? _model,
    );
    addTearDown(node.close);
    // The ports of a gateway on the same machine are somebody else's.
    await node.run(
      (n) => n.runtime.config.patch({
        'gateway': {'enabled': false},
      }),
    );
    return node;
  }

  test('a conversation uses the model there and the phone here', () async {
    final host = phone();
    final node = await start(host);
    await node.run((n) => n.runtime.models.connect('fake', apiKey: 'key'));
    expect(host.secrets.values.values, anyElement(contains('key')));

    final end = node.watch(_turnEnds).first;
    await node.ask('Turn on the light');
    expect(await end, 'There is light.');
    expect(host.tools.calls.single.name, 'flashlight');
    expect(host.tools.calls.single.arguments, {'on': true});
    expect(host.leases.all, isNotEmpty);
  });

  test('follows a value', () async {
    final node = await start(phone());
    final titles = StreamIterator(node.watch(_agentNames));
    expect(await titles.moveNext(), isTrue);
    final before = titles.current;
    await node.rename('Lobster');
    await titles.moveNext();
    expect(
      [before, titles.current],
      [
        isNot(['Lobster']),
        ['Lobster'],
      ],
    );
    await titles.cancel();
  });

  test('the app speaks to it as a client of Hermes', () async {
    final node = await start(phone());
    final socket = node.openSocket();
    final first = jsonDecode(await socket.messages.first) as Map;
    expect(first['method'], 'event');
    expect((first['params'] as Map)['type'], 'gateway.ready');
    await socket.close();

    final status = await node.http.send(HttpCall('GET', '/api/status'));
    expect(status.status, 200);
    expect(status.jsonObject, isNotEmpty);
  });

  test('says why it could not start', () async {
    await expectLater(
      start(phone(), llm: _broken),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('log lines arrive in the isolate of the app', () async {
    final lines = <String>[];
    final subscription = Logger.root.onRecord.listen(
      (record) => lines.add('${record.loggerName}: ${record.message}'),
    );
    addTearDown(subscription.cancel);
    final node = await start(phone());
    await node.run(
      (_) => Logger(
        'there',
      ).warning('Failed', 'Authorization: Bearer abcdefghijklmnopqrstuvwxyz'),
    );
    expect(
      lines.where((line) => line.startsWith('there')).single,
      allOf(contains('Failed'), isNot(contains('abcdefghijkl'))),
    );
  });

  test('when the isolate dies, nothing waits for it any more', () async {
    final host = phone();
    final node = await start(host);
    final socket = node.openSocket();
    expect(await socket.messages.first, isNotEmpty);
    final never = expectLater(node.run(_never), throwsA(isA<RemoteGone>()));
    final following = expectLater(
      node.watch(_silence),
      emitsInOrder([emitsError(isA<RemoteGone>()), emitsDone]),
    );
    unawaited(node.run(_holdLease));
    while (host.leases.held.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }

    // As when there is no memory left for it.
    await node.run(_die).then<void>((_) {}, onError: (_) {});
    await node.ended;
    await never;
    await following;
    await socket.done;
    await expectLater(
      node.http.send(HttpCall('GET', '/api/status')),
      throwsA(isA<RemoteGone>()),
    );
    expect(node.openSocket().done, completes);
    // The phone can sleep again.
    expect(host.leases.held, isEmpty);

    // Its files are free for the next one.
    final next = await start(phone());
    expect(await next.run((n) => n.runtime.agents.all.length), 1);
  });

  test('one that has closed has ended', () async {
    final node = await start(phone());
    var hasEnded = false;
    unawaited(node.ended.then((_) => hasEnded = true));
    await node.close();
    expect(hasEnded, isTrue);
  });

  test('data stays, and nothing answers after closing', () async {
    final first = await start(phone());
    await first.rename('Lobster');
    await first.close();
    await expectLater(
      first.run((n) => n.runtime.identity.version),
      throwsA(isA<RemoteGone>()),
    );

    final second = await start(phone());
    expect(await second.watch(_agentNames).first, ['Lobster']);
  });
}

Future<void> _never(LocalNode node) => Completer<void>().future;

Stream<int> _silence(LocalNode node) => StreamController<int>().stream;

Future<void> _holdLease(LocalNode node) async {
  await node.runtime.host.leases.acquire(WorkKind.turn);
}

void _die(LocalNode node) => Isolate.current.kill(priority: Isolate.immediate);

Stream<String> _turnEnds(LocalNode node) => node.runtime.events
    .where((event) => event is TurnCompleted)
    .map((event) => (event as TurnCompleted).text);

Stream<List<String>> _agentNames(LocalNode node) => following(
  () => [for (final agent in node.runtime.agents.all) agent.name],
  node.runtime.events.where(
    (event) => event is CatalogChanged && event.catalog == Catalog.agents,
  ),
);

extension on NodeIsolate {
  Future<void> ask(String text) => run((node) async {
    final runtime = node.runtime;
    final session = await runtime.sessions.create(
      const NewSession(requestId: 'new', source: SessionSource.app),
      by: Principal.owner,
    );
    await runtime.prompts.submit(
      PromptSubmission(sessionId: session.id, submissionId: 'one', text: text),
      by: Principal.owner,
    );
  });

  Future<void> rename(String name) => run((node) async {
    final agents = node.runtime.agents;
    await agents.save(agents.defaultAgent.copyWith(name: name));
  });
}
