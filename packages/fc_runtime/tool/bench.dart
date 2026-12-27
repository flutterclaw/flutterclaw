// Measures the runtime on a phone that was used for years. Run it with
//
//     dart run tool/bench.dart [sessions] [messages]
//
// It writes to a temporary directory and uses no network.
// ignore_for_file: avoid_print

import 'dart:io';
import 'dart:math';

import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/local_runtime.dart' show kernelOf;
import 'package:fc_runtime/src/store/message_store.dart';
import 'package:fc_runtime/testing.dart';

/// Messages of the one conversation that never ends.
const int _longSession = 5000;

Future<void> main(List<String> arguments) async {
  final sessions = _argument(arguments, 0, 1000);
  final messages = _argument(arguments, 1, 50000);
  final directory = Directory.systemTemp.createTempSync('fc_bench_');
  try {
    final home = '${directory.path}/home';
    final watch = Stopwatch()..start();
    final longId = await _fill(home, sessions: sessions, messages: messages);
    final database = File('$home/state.db').lengthSync();
    print(
      '$sessions sessions, $messages messages, '
      '${(database / (1 << 20)).toStringAsFixed(1)} MB, '
      'written in ${watch.elapsed.inMilliseconds} ms',
    );
    await _measure(home, longId);
  } finally {
    directory.deleteSync(recursive: true);
  }
}

int _argument(List<String> arguments, int index, int fallback) =>
    arguments.length > index
    ? int.tryParse(arguments[index]) ?? fallback
    : fallback;

Future<LocalRuntime> _open(String home) => LocalRuntime.open(
  home: home,
  host: FakeHost(),
  llm: ({required providers, required credentials, required environment}) =>
      ScriptedModel(),
  version: '2.0.0',
);

/// Returns the id of the long session.
Future<String> _fill(
  String home, {
  required int sessions,
  required int messages,
}) async {
  final random = Random(7);
  final runtime = await _open(home);
  await runtime.models.connect('fake', apiKey: 'bench');
  final store = kernelOf(runtime).store;
  final start = DateTime.now().toUtc().subtract(const Duration(days: 700));
  final short = max(0, messages - _longSession) ~/ max(1, sessions - 1);
  late String longId;
  for (var i = 0; i < sessions; i++) {
    final session = await runtime.sessions.create(
      NewSession(
        requestId: 'bench-$i',
        title: 'Chat $i about ${_words(random, 3)}',
        source: i % 4 == 0 ? 'telegram' : SessionSource.app,
      ),
      by: Principal.owner,
    );
    if (i == 0) longId = session.id;
    final count = i == 0 ? messages - short * (sessions - 1) : short;
    store.transaction(() {
      for (var j = 0; j < count; j++) {
        store.messages.append(
          session.id,
          MessageDraft(
            role: j.isEven ? 'user' : 'assistant',
            at: start.add(Duration(minutes: i * 1000 + j)),
            text: _words(random, j.isEven ? 15 : 60),
          ),
        );
      }
    });
  }
  await runtime.close();
  return longId;
}

/// Words with the uneven distribution of a natural language.
String _words(Random random, int count) => [
  for (var i = 0; i < count; i++)
    'w${(pow(random.nextDouble(), 3) * 8000).toInt().toRadixString(36)}',
].join(' ');

Future<void> _measure(String home, String longId) async {
  await _report('open', 10, () async {
    final watch = Stopwatch()..start();
    final runtime = await _open(home);
    watch.stop();
    await runtime.close();
    return watch.elapsedMicroseconds;
  });

  final runtime = await _open(home);
  final sessions = runtime.sessions;
  var requests = 0;
  Future<int> submit(String sessionId, bool Function(RuntimeEvent) isIt) async {
    final watch = Stopwatch()..start();
    var micros = 0;
    final subscription = runtime.events.listen((event) {
      if (micros == 0 && isIt(event)) micros = watch.elapsedMicroseconds;
    });
    final done = runtime.events.firstWhere((event) => event is TurnCompleted);
    await runtime.prompts.submit(
      PromptSubmission(
        sessionId: sessionId,
        submissionId: 'bench-${requests++}',
        text: 'Hello',
      ),
      by: Principal.owner,
    );
    await done;
    await subscription.cancel();
    return micros;
  }

  Future<String> fresh() async => (await sessions.create(
    NewSession(requestId: 'bench-new-${requests++}'),
    by: Principal.owner,
  )).id;

  bool isFirst(RuntimeEvent event) => event is SessionStateChanged;
  bool isText(RuntimeEvent event) => event is TextStreamed;
  await _report(
    'submit to first event',
    30,
    () async => submit(await fresh(), isFirst),
  );
  await _report(
    'submit to first text, new session',
    30,
    () async => submit(await fresh(), isText),
  );
  await _report(
    'submit to first text, long session',
    10,
    () => submit(longId, isText),
  );
  _time('list 50 sessions', () => sessions.list(const SessionQuery(limit: 50)));
  _time('list the next 50', () {
    final first = sessions.list(const SessionQuery(limit: 50));
    return sessions.list(SessionQuery(limit: 50, cursor: first.nextCursor));
  });
  _time(
    'open the long session (100 messages)',
    () => sessions.snapshot(longId),
  );
  final newest = sessions.messages(longId, const MessageQuery()).messages;
  _time(
    'page back 50 messages in it',
    () => sessions.messages(
      longId,
      MessageQuery(limit: 50, beforeId: newest.first.id),
    ),
  );
  for (final (name, text) in [
    ('search a rare word', 'w5zz'),
    ('search a common word', 'w1'),
    ('search two words', 'w1 w2'),
  ]) {
    final hits = sessions.search(text).length;
    _time('$name ($hits hits)', () => sessions.search(text));
  }
  final watch = Stopwatch()..start();
  await runtime.close();
  print('${'close'.padRight(42)}${_ms(watch.elapsedMicroseconds)}');
}

void _time(String name, Object? Function() body) {
  final times = <int>[];
  for (var i = 0; i < 30; i++) {
    final watch = Stopwatch()..start();
    body();
    times.add(watch.elapsedMicroseconds);
  }
  _print(name, times);
}

Future<void> _report(
  String name,
  int count,
  Future<int> Function() body,
) async {
  final times = <int>[];
  for (var i = 0; i < count; i++) {
    times.add(await body());
  }
  _print(name, times);
}

void _print(String name, List<int> times) {
  final first = times.first;
  times.sort();
  print(
    '${name.padRight(42)}'
    'median ${_ms(times[times.length ~/ 2])}'
    '   worst ${_ms(times.last)}'
    '   first ${_ms(first)}',
  );
}

String _ms(int micros) =>
    '${(micros / 1000).toStringAsFixed(2)} ms'.padLeft(10);
