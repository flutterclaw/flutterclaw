// Measures what a client gets over the network when it opens a chat of 500
// messages, and while an answer is written. Run it with
//
//     dart run tool/bench.dart
//
// It writes to a temporary directory and uses loopback only.
// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/fc_gateway.dart';
import 'package:fc_llm/fc_llm.dart' show ToolCallPart;
import 'package:fc_openclaw/fc_openclaw.dart' hide ToolCallPart;
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/local_runtime.dart' show kernelOf;
import 'package:fc_runtime/src/store/message_store.dart';
import 'package:fc_runtime/testing.dart';

const int _messages = 500;

/// Characters of each result of a tool, like a page that was read.
const int _toolResult = 8000;

Future<void> main() async {
  final directory = Directory.systemTemp.createTempSync('fc_bench_');
  final model = ScriptedModel();
  final runtime = await LocalRuntime.open(
    home: '${directory.path}/home',
    host: FakeHost(),
    llm: ({required providers, required credentials, required environment}) =>
        model,
    version: '2.0.0',
  );
  try {
    await runtime.models.connect('fake', apiKey: 'bench');
    final id = await _chat(runtime);
    final port = await _freePort();
    await runtime.config.patch({
      'gateway': {'port': await _freePort(), 'openclaw_port': port},
    });
    final gateway = ClawGateway(
      runtime: runtime,
      clients: ClientStore(GatewayDb.memory()),
    );
    await gateway.start();
    await _hermes(gateway, model, id);
    await _openClaw(gateway, port);
    await gateway.close();
  } finally {
    await runtime.close();
    directory.deleteSync(recursive: true);
  }
}

/// A chat in which every fifth message is the result of a tool.
Future<String> _chat(LocalRuntime runtime) async {
  final session = await runtime.sessions.create(
    const NewSession(requestId: 'bench', title: 'Bench'),
    by: Principal.owner,
  );
  final store = kernelOf(runtime).store;
  final start = DateTime.now().toUtc().subtract(const Duration(days: 3));
  store.transaction(() {
    for (var i = 0; i < _messages; i++) {
      final at = start.add(Duration(minutes: i));
      store.messages.append(session.id, switch (i % 5) {
        0 => MessageDraft(
          role: 'user',
          at: at,
          text: 'What about $i, and why?',
        ),
        1 || 3 => MessageDraft(
          role: 'assistant',
          at: at,
          text: 'Let me look.',
          toolCalls: [
            ToolCallPart(
              id: 'call-$i',
              name: 'web_fetch',
              argumentsJson: '{"url":"https://example.com/$i"}',
            ),
          ],
        ),
        2 => MessageDraft(
          role: 'tool',
          at: at,
          toolCallId: 'call-${i - 1}',
          toolName: 'web_fetch',
          text: 'A line of the page number $i. ' * (_toolResult ~/ 30),
        ),
        _ => MessageDraft(
          role: 'assistant',
          at: at,
          text: 'Number $i is fine. ${'It is like the others. ' * 12}',
        ),
      });
    }
  });
  return session.id;
}

Future<void> _hermes(
  ClawGateway gateway,
  ScriptedModel model,
  String id,
) async {
  final socket = gateway.connectApp();
  final wire = _Counter(socket);
  for (final (name, options) in [
    ('Hermes, session.resume', <String, Object?>{}),
    ('Hermes, the same as desktop clients ask', {'display_projection': true}),
  ]) {
    _print(
      name,
      await wire.measure(
        () => wire.call('session.resume', {'session_id': id, ...options}),
      ),
    );
  }
  _print(
    'Hermes, session.resume without the messages',
    await wire.measure(
      () => wire.call('session.resume', {
        'session_id': id,
        'omit_messages': true,
      }),
    ),
  );
  // What the app asks for when somebody opens the chat.
  final watch = Stopwatch()..start();
  final page = await gateway.callFromApp(
    HttpCall(
      'GET',
      '/api/sessions/$id/messages',
      query: {
        'limit': '100',
        'order': 'latest',
        'include_compacted': 'true',
        'inline_images': 'false',
        'tool_preview_chars': '16384',
      },
    ),
  );
  _print('Hermes, the last 100 messages (REST)', (
    frames: 1,
    bytes: page.body.length,
    time: watch.elapsed,
  ));

  // As fast as an ordinary model writes.
  const pieces = 200;
  model.says(
    'word ' * pieces,
    chunk: 5,
    pause: const Duration(milliseconds: 10),
  );
  final answer = await wire.measure(() async {
    await wire.call('prompt.submit', {
      'session_id': id,
      'submission_id': 'bench',
      'text': 'Hello',
    });
    await wire.event('message.complete');
  });
  _print('Hermes, an answer of $pieces pieces in 2 s', answer);
  await socket.close();
}

Future<void> _openClaw(ClawGateway gateway, int port) async {
  final connection = OpenClawConnection(
    target: GatewayTarget(
      id: 'bench',
      addresses: [GatewayAddress.parse('ws://127.0.0.1:$port')],
    ),
    identity: await DeviceIdentity.fromSeed(List.filled(32, 1)),
    client: ClientIdentity.android(
      appVersion: '2.0.0',
      deviceName: 'Bench',
      osVersion: '16',
    ),
    profile: const OperatorProfile(scopes: ['operator.read', 'operator.write']),
    tokens: DeviceTokenStore(MemorySecretStore()),
    credential: SharedToken(
      gateway.context.clients.createKey(label: 'Bench').token,
    ),
    timings: const ConnectionTimings(
      pairingChecks: [Duration(milliseconds: 20)],
    ),
  );
  final pairing = gateway.context.pairing;
  final news = pairing.news.listen((news) {
    if (news is PairingRequested) pairing.approve(news.request.id);
  });
  connection.start();
  await connection.whenReady();
  final list = await connection.request('sessions.list', params: const {});
  final key = list.objects('sessions').first.str('key')!;
  final watch = Stopwatch()..start();
  final history = await connection.request(
    'chat.history',
    params: {'sessionKey': key},
  );
  final time = watch.elapsed;
  final bytes = utf8.encode(jsonEncode(history));
  _print('OpenClaw, chat.history (its default, 200)', (
    frames: 1,
    bytes: bytes.length,
    time: time,
  ));
  await news.cancel();
  await connection.close();
}

Future<int> _freePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

/// What came for one question.
typedef _Cost = ({int frames, int bytes, Duration time});

/// A client that counts what it gets.
final class _Counter {
  _Counter(this._socket) {
    _socket.messages.listen((text) {
      _frames.add(utf8.encode(text));
      _news.add(jsonDecode(text) as JsonMap);
    });
  }

  final MessageSocket _socket;
  final List<List<int>> _frames = [];
  final StreamController<JsonMap> _news = StreamController.broadcast();
  int _calls = 0;

  Future<void> call(String method, JsonMap params) async {
    final id = ++_calls;
    final answered = _news.stream.firstWhere((frame) => frame['id'] == id);
    _socket.send(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': id,
        'method': method,
        'params': params,
      }),
    );
    final answer = await answered;
    if (answer['error'] case final error?) throw StateError('$method: $error');
  }

  Future<void> event(String type) => _news.stream.firstWhere(
    (frame) => frame.object('params')?['type'] == type,
  );

  Future<_Cost> measure(Future<void> Function() body) async {
    _frames.clear();
    final watch = Stopwatch()..start();
    await body();
    return (
      frames: _frames.length,
      bytes: _frames.fold(0, (sum, frame) => sum + frame.length),
      time: watch.elapsed,
    );
  }
}

void _print(String name, _Cost cost) {
  String kb(int bytes) => '${(bytes / 1024).toStringAsFixed(1)} KB'.padLeft(9);
  print(
    '${name.padRight(46)}${kb(cost.bytes)}  '
    '${'${cost.frames}'.padLeft(4)} frames  '
    '${(cost.time.inMicroseconds / 1000).toStringAsFixed(1).padLeft(7)} ms',
  );
}
