import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/engine/progress_watch.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

const String _stub = 'Same result as the previous identical call';
const String _notRead = 'you have not read all of it';

String _textOf(LlmMessage message) => [
  for (final part in message.parts)
    ...switch (part) {
      TextPart(:final text) => [text],
      ToolCallPart(:final argumentsJson) => [argumentsJson],
      ToolResultPart(:final parts) => [
        for (final part in parts.whereType<TextPart>()) part.text,
      ],
      _ => const <String>[],
    },
].join();

/// What the model reads of the conversation in [request].
String _textIn(LlmRequest request) => request.messages.map(_textOf).join('\n');

/// A phone with a model whose window is small, and files to fill it.
final class _Phone {
  _Phone(this.phone);

  static Future<_Phone> open() async => _Phone(
    await TestRuntime.open(
      tearDown: addTearDown,
      config: {
        'model': {'default': 'fake/other-model'},
        'providers': {
          'fake': {'context_window': 32000},
        },
      },
    ),
  );

  final TestRuntime phone;
  var _calls = 0;

  File file(String name) =>
      File('${phone.runtime.agents.defaultAgent.workspace}/$name');

  void put(String name, {int lines = 250}) => file(name).writeAsStringSync(
    [
      for (var i = 1; i <= lines; i++)
        '$name: the code of room $i is ${i * 7919}.',
    ].join('\n'),
  );

  /// The next step of the model. It takes as many tokens as it looks like, or
  /// [input].
  void calls(String tool, JsonMap arguments, {int? input}) =>
      phone.model.answers((request) {
        final size =
            request.system.stable.length +
            request.system.context.length +
            _textIn(request).length;
        return FakeLlm.callTools([
          ToolCallPart(
            id: 'c${++_calls}',
            name: tool,
            argumentsJson: canonicalJson(arguments),
          ),
        ], usage: LlmUsage(input: input ?? size ~/ 4, output: 20, calls: 1))(
          request,
        );
      });

  void reads(String name, {int? input}) =>
      calls('read_file', {'path': name}, input: input);

  void writes(String name) =>
      calls('write_file', {'path': name, 'content': 'new'});

  String get lastResult => _textOf(phone.model.requests.last.messages.last);

  Iterable<LlmRequest> get summaries => phone.model.asideRequests.where(
    (request) => request.purpose == LlmPurpose.compaction,
  );

  Future<void> change(SessionChange change) async {
    final session = phone.runtime.sessions.find(phone.sessionId)!;
    final receipt = await phone.runtime.sessions.mutate(
      SessionMutation(
        sessionId: session.id,
        requestId: 'change-${_calls++}',
        change: change,
      ),
      by: Principal.owner,
    );
    expect(receipt.status, MutationStatus.applied);
  }
}

void main() {
  test('what a summary removed can be read again, and once only', () async {
    final it = await _Phone.open()
      ..put('rules.txt', lines: 120);
    it.reads('rules.txt');
    for (var i = 0; i < 9; i++) {
      it
        ..put('log$i.txt')
        ..reads('log$i.txt');
    }
    it
      ..reads('rules.txt')
      ..reads('rules.txt');
    it.phone.model.says('done');
    await it.phone.ask('What is the code of room 77? Read everything first.');
    final requests = it.phone.model.requests;
    expect(it.summaries, isNotEmpty);
    expect(_textIn(requests.last), contains('rules.txt: the code of room 77 '));
    expect(it.lastResult, contains(_stub));
  });

  test('what was only shortened can be read again', () async {
    final phone = await TestRuntime.open(tearDown: addTearDown);
    final it = _Phone(phone)..put('plan.md', lines: 120);
    it.reads('plan.md', input: 10);
    for (var i = 1; i <= 8; i++) {
      it
        ..put('page$i.md', lines: 100)
        ..reads('page$i.md', input: i == 8 ? 97000 : 10);
    }
    it.reads('plan.md', input: 10);
    phone.model.says('done');
    await phone.ask('Read the plan and the eight pages.');
    final before = phone.model.requests[phone.model.requests.length - 2];
    expect(_textIn(before), isNot(contains('plan.md: the code of room 77 ')));
    expect(it.lastResult, contains('plan.md: the code of room 77 '));
  });

  test('many files that were read before are not taken for a circle', () async {
    final it = await _Phone.open();
    for (var i = 0; i < 20; i++) {
      it
        ..put('log$i.txt', lines: 100)
        ..reads('log$i.txt');
    }
    for (var i = 0; i < 12; i++) {
      it.reads('log$i.txt');
    }
    it.phone.model.says('done');
    final end = await it.phone.ask('Compare the logs.');
    expect(end.text, 'done');
    expect(it.phone.model.requests.last.tools, isNotEmpty);
  });

  test('reading and losing the same thing for ever ends', () async {
    final it = await _Phone.open()
      ..put('a.txt')
      ..put('b.txt')
      ..put('c.txt')
      ..put('d.txt')
      ..put('e.txt');
    for (var i = 0; i < 110; i++) {
      it.reads('${'abcde'[i % 5]}.txt');
    }
    final end = await it.phone.ask('Compare the files.');
    expect(end.status, isNot(TurnStatus.interrupted));
    expect(
      it.phone.model.requests.length,
      lessThan(
        (ProgressWatch.maxFreshStarts + 1) * (5 + ProgressWatch.patience) + 5,
      ),
    );
  });

  group('a file that went out of the conversation is not replaced', () {
    Future<_Phone> reader() async {
      final it = await _Phone.open()
        ..put('diary.txt', lines: 120)
        ..reads('diary.txt');
      it.phone.model.says('I have read it.');
      await it.phone.ask('Read my diary.');
      return it;
    }

    Future<void> expectRefused(_Phone it) async {
      it.writes('diary.txt');
      it.phone.model.says('done');
      await it.phone.ask('Put "new" into it.');
      expect(it.lastResult, contains(_notRead));
      expect(it.file('diary.txt').readAsStringSync(), contains('room 77'));
      it
        ..reads('diary.txt')
        ..writes('diary.txt');
      it.phone.model.says('done');
      await it.phone.ask('Read it first.');
      expect(it.file('diary.txt').readAsStringSync(), 'new');
    }

    test('while it is there, it can be', () async {
      final it = await reader();
      it.writes('diary.txt');
      it.phone.model.says('done');
      await it.phone.ask('Put "new" into it.');
      expect(it.file('diary.txt').readAsStringSync(), 'new');
    });

    test('after a summary', () async {
      final it = await reader();
      for (var i = 0; i < 9; i++) {
        it
          ..put('log$i.txt')
          ..reads('log$i.txt');
      }
      it.phone.model.says('done');
      await it.phone.ask('Read the logs.');
      expect(it.summaries, isNotEmpty);
      await expectRefused(it);
    });

    test('after a summary on request', () async {
      final it = await reader();
      for (var i = 0; i < 4; i++) {
        it
          ..put('log$i.txt')
          ..reads('log$i.txt');
      }
      it.phone.model.says('Fine.');
      await it.phone.ask('Read the logs.');
      await it.change(const CompactSession());
      await expectRefused(it);
    });

    test('after going back', () async {
      final it = await reader();
      final first = it.phone.runtime.sessions
          .messages(it.phone.sessionId, const MessageQuery(limit: 10))
          .messages
          .firstWhere((message) => message.role == 'user');
      await it.change(RewindSession(first.id));
      await expectRefused(it);
    });
  });
}
