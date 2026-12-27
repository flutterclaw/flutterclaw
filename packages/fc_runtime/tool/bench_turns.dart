// Measures what the runtime adds to the wait for a model, and what it costs to
// start and to keep. Run it with
//
//     dart build cli -t tool/bench_turns.dart -o /tmp/fc_bench
//     /tmp/fc_bench/bundle/bin/bench_turns
//
// which is compiled like the app on a phone. `dart run tool/bench_turns.dart`
// also works, takes longer for everything, and can tell what memory is in use.
//
// It writes to a temporary directory and uses no network. The model is a script
// that answers at once, so what is measured is our own work.
// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:developer';
import 'dart:io';

import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/local_runtime.dart' show kernelOf;
import 'package:fc_runtime/src/store/message_store.dart';
import 'package:fc_runtime/testing.dart';

Future<void> main() async {
  await _start();
  await _turns();
  await _deltas();
  await _memory();
  await _client();
}

/// Opening the data directory, until prompts are taken.
Future<void> _start() async {
  for (final chats in const [0, 100, 2000]) {
    final directory = Directory.systemTemp.createTempSync('fc_bench_');
    final home = '${directory.path}/home';
    var runtime = await _open(home, ScriptedModel());
    await runtime.models.connect('fake', apiKey: 'bench');
    for (var i = 0; i < chats; i++) {
      final id = (await runtime.sessions.create(
        NewSession(requestId: 'bench-$i', title: 'Chat $i'),
        by: Principal.owner,
      )).id;
      _fill(runtime, id, 20);
    }
    await runtime.close();
    final times = <int>[];
    for (var i = 0; i < 15; i++) {
      final watch = Stopwatch()..start();
      runtime = await _open(home, ScriptedModel());
      times.add(watch.elapsedMicroseconds);
      await runtime.close();
    }
    _print('start with $chats chats', times);
    directory.deleteSync(recursive: true);
  }
}

/// From the prompt to the moment the request reaches the model client.
Future<void> _turns() async {
  for (final length in const [0, 200, 2000]) {
    await _with((runtime, model) async {
      final admitted = <int>[];
      final sent = <int>[];
      final ended = <int>[];
      for (var i = 0; i < 40; i++) {
        final id = await _session(runtime, i, messages: length);
        final watch = Stopwatch()..start();
        late final int left;
        late final int answered;
        model.answers((request) async* {
          left = watch.elapsedMicroseconds;
          yield LlmStarted(request.models.first);
          yield const TextDelta('Hello');
          answered = watch.elapsedMicroseconds;
          yield _completed(request, 'Hello');
        });
        final end = runtime.events.firstWhere((e) => e is TurnCompleted);
        await _submit(runtime, id, i);
        admitted.add(watch.elapsedMicroseconds);
        await end;
        sent.add(left);
        ended.add(watch.elapsedMicroseconds - answered);
      }
      _print('prompt stored, $length messages before it', admitted);
      _print('request leaves, $length messages before it', sent);
      _print('end of the turn after the last text', ended);
    });
  }
}

LlmCompleted _completed(LlmRequest request, String text) => LlmCompleted(
  message: LlmMessage.assistant(text),
  finish: LlmFinish.stop,
  usage: const LlmUsage(input: 10, output: 5, calls: 1),
  model: request.models.first,
);

/// What one piece of text costs, for a short and for a very long answer: the
/// price must not grow with the length. The whole turn is measured, with a
/// client that listens, and divided by the number of pieces.
Future<void> _deltas() async {
  for (final pieces in const [1000, 10000]) {
    await _with((runtime, model) async {
      final times = <int>[];
      final text = 'word ' * pieces;
      for (var i = 0; i < 12; i++) {
        final id = await _session(runtime, i);
        model.answers((request) async* {
          yield LlmStarted(request.models.first);
          for (var j = 0; j < pieces; j++) {
            yield const TextDelta('word ');
          }
          yield _completed(request, text);
        });
        final end = runtime.events.firstWhere((e) => e is TurnCompleted);
        final watch = Stopwatch()..start();
        await _submit(runtime, id, i);
        await end;
        times.add(watch.elapsedMicroseconds);
      }
      _print('a turn of $pieces pieces', times);
      times.sort();
      final each = times[times.length ~/ 2] / pieces;
      print('  that is ${each.toStringAsFixed(1)} µs for each piece');
    });
  }
}

/// Whether anything of a turn stays behind in memory.
Future<void> _memory() => _with((runtime, model) async {
  final directory = Directory.systemTemp.createTempSync('fc_heap_');
  final chats = [for (var i = 0; i < 5; i++) await _session(runtime, i)];
  Future<void> turns(int from, int count) async {
    for (var i = from; i < from + count; i++) {
      model.says('An answer of an ordinary length. ' * 30, chunk: 12);
      final end = runtime.events.firstWhere((e) => e is TurnCompleted);
      await _submit(runtime, chats[i % chats.length], i);
      await end;
    }
  }

  void report(String name) {
    // Only what is still in use ends up in a snapshot. A compiled program
    // cannot write one.
    var live = '';
    try {
      final file = '${directory.path}/heap';
      NativeRuntime.writeHeapSnapshotToFile(file);
      final megabytes = File(file).lengthSync() / (1 << 20);
      live = 'live ${megabytes.toStringAsFixed(2)} MB (snapshot)   ';
    } on UnsupportedError {
      // Then the whole process has to do.
    }
    final process = ProcessInfo.currentRss / (1 << 20);
    print(
      '${name.padRight(46)}${live}process ${process.toStringAsFixed(0)} MB',
    );
  }

  report('memory before the first turn');
  await turns(0, 10);
  report('after 10 turns');
  await turns(10, 40);
  report('after 50 turns');
  await turns(50, 150);
  report('after 200 turns');
  directory.deleteSync(recursive: true);
});

/// What a client asks for when somebody opens a chat.
Future<void> _client() => _with((runtime, _) async {
  final id = await _session(runtime, 0, messages: 500);
  final times = <int>[];
  for (var i = 0; i < 30; i++) {
    final watch = Stopwatch()..start();
    runtime.sessions.snapshot(id);
    times.add(watch.elapsedMicroseconds);
  }
  final snapshot = runtime.sessions.snapshot(id);
  final text = [for (final message in snapshot.messages!) message.text]
      .join()
      .length;
  _print(
    'open a chat of 500: ${snapshot.messages!.length} messages, '
    '${text ~/ 1024} KB',
    times,
  );
});

Future<LocalRuntime> _open(String home, ScriptedModel model) =>
    LocalRuntime.open(
      home: home,
      host: FakeHost(),
      llm: ({required providers, required credentials, required environment}) =>
          model,
      version: '2.0.0',
    );

Future<void> _with(
  Future<void> Function(LocalRuntime runtime, ScriptedModel model) body,
) async {
  final directory = Directory.systemTemp.createTempSync('fc_bench_');
  final model = ScriptedModel();
  final runtime = await _open('${directory.path}/home', model);
  try {
    await runtime.models.connect('fake', apiKey: 'bench');
    await body(runtime, model);
  } finally {
    await runtime.close();
    directory.deleteSync(recursive: true);
  }
}

Future<String> _session(
  LocalRuntime runtime,
  int number, {
  int messages = 0,
}) async {
  final session = await runtime.sessions.create(
    NewSession(requestId: 'bench-new-$number', title: 'Chat'),
    by: Principal.owner,
  );
  _fill(runtime, session.id, messages);
  return session.id;
}

void _fill(LocalRuntime runtime, String sessionId, int count) {
  final store = kernelOf(runtime).store;
  final start = DateTime.now().toUtc().subtract(const Duration(days: 3));
  store.transaction(() {
    for (var i = 0; i < count; i++) {
      store.messages.append(
        sessionId,
        MessageDraft(
          role: i.isEven ? 'user' : 'assistant',
          at: start.add(Duration(minutes: i)),
          text: i.isEven
              ? 'What about number $i, and why?'
              : 'Number $i is fine. ${'It is like the others. ' * 12}',
        ),
      );
    }
  });
}

Future<void> _submit(LocalRuntime runtime, String sessionId, int number) =>
    runtime.prompts.submit(
      PromptSubmission(
        sessionId: sessionId,
        submissionId: 'bench-$number',
        text: 'Hello',
      ),
      by: Principal.owner,
    );

void _print(String name, List<int> micros) {
  final first = micros.first;
  final sorted = [...micros]..sort();
  String ms(int value) => '${(value / 1000).toStringAsFixed(2)} ms';
  print(
    '${name.padRight(46)}'
    'median ${ms(sorted[sorted.length ~/ 2]).padLeft(9)}   '
    'best ${ms(sorted.first).padLeft(9)}   '
    'worst ${ms(sorted.last).padLeft(9)}   '
    'first ${ms(first).padLeft(9)}',
  );
}
