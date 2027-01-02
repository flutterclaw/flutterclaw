import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import '../support/api.dart';
import 'support/server.dart';

void main() {
  late Server server;

  setUp(
    () => server = Server()
      ..userRow('Do it', id: 'one')
      ..start(id: 'one', text: 'Do it')
      ..step(1),
  );

  void end(String text, JsonMap more) => server.event('message.complete', {
    'text': text,
    'status': 'complete',
    'outcome': 'completed',
    ...more,
  });

  List<TimelineItem> items() => server.book.items;
  AgentReply? reply() => items().whereType<AgentReply>().lastOrNull;
  ChatFailure? failure() => items().whereType<ChatFailure>().lastOrNull;
  Work? work() => items().whereType<Work>().lastOrNull;

  group('An answer that a limit cut off', () {
    test('is incomplete when the model may not write more', () {
      server.say('Once upon a');
      end('Once upon a', {'stop_reason': 'max_tokens'});
      expect(reply()?.end, ReplyEnd.cut);

      server
        ..agentRow('Once upon a')
        ..load();
      expect(reply()?.end, ReplyEnd.cut);
    });

    test('says that the agent may not do more steps', () {
      server.tool('ls');
      end('I have got this far.', {'stop_reason': 'max_turn_requests'});
      expect(reply()?.text, 'I have got this far.');
      expect(failure()?.kind, FailureKind.stepLimit);
    });

    test('has the reason that the server gives', () {
      end('', {
        'status': 'error',
        'outcome': 'failed',
        'stop_reason': 'max_tokens',
        'error': 'No credit',
        'failure_reason': 'billing',
      });
      expect(failure()?.kind, FailureKind.noCredit);
    });
  });

  group('A wake that the agent does not answer', () {
    setUp(() {
      server
        ..say('Hi')
        ..end('Hi')
        ..generation = 2
        ..start()
        ..step(1);
    });

    void end() => server.event('message.complete', {
      'text': '',
      'status': 'complete',
      'outcome': 'completed',
      'silent': true,
    });

    test('leaves nothing of what it thought', () {
      server.event('reasoning.delta', {'text': 'Nothing new'});
      expect(work()?.entries, hasLength(1));
      end();
      expect(items(), hasLength(2));
      expect(items().last, isA<AgentReply>());
      expect(server.book.isRunning, isFalse);
    });

    test('keeps what it said before its tools', () {
      server
        ..event('reasoning.delta', {'text': 'The door, then'})
        ..say('I look at the door.')
        ..tool('ls')
        ..step(2)
        ..say('[SILENT]')
        ..event('turn.finishing');
      end();
      final said = items().whereType<Work>().single.entries;
      expect(said.whereType<Interim>().single.text, 'I look at the door.');
      expect(said, hasLength(2));
      expect(items().whereType<AgentReply>().map((it) => it.text), ['Hi']);
    });

    test('keeps what it did apart from what comes next', () {
      server
        ..event('reasoning.delta', {'text': 'Let me look'})
        ..tool('ls');
      end();
      expect(work()?.entries.single, isA<ToolStep>());
      expect(items().whereType<AgentReply>(), hasLength(1));

      server
        ..generation = 3
        ..start()
        ..step(1)
        ..say('News')
        ..end('News');
      expect(items().whereType<AgentReply>().map((it) => it.text), [
        'Hi',
        'News',
      ]);
      expect(items().whereType<Work>(), hasLength(1));
    });
  });

  group('A server that says how far the model is', () {
    test('ends a wait and the tools when the model thinks', () {
      server
        ..call('ls')
        ..event('status.update', {
          'kind': 'lifecycle',
          'text': 'Retrying in 20s',
        });
      expect(work()?.waitsFor, isNotNull);
      server.event('reasoning.started');
      expect(work()?.waitsFor, isNull);
      expect(work()?.isRunning, isTrue);
      expect((work()!.entries.single as ToolStep).state, StepState.done);
    });

    test('ends the writing, but not the turn, when the model is done', () {
      server.say('Hello');
      expect(reply()?.isLive, isTrue);
      expect(server.event('turn.finishing'), isTrue);
      expect(reply()?.isLive, isFalse);
      expect(reply()?.text, 'Hello');
      expect(server.book.isRunning, isTrue);

      server.end('Hello');
      expect(server.book.isRunning, isFalse);
      expect(items().whereType<AgentReply>(), hasLength(1));
    });
  });

  group('The line of a Hermes server', () {
    WorkPause? pause() => work()?.waitsFor;
    void line(String text) => server.event('thinking.delta', {'text': text});

    test('says what the model waits for', () {
      line("🌐 Waiting for network — can't reach api.example.com. Ctrl+C");
      expect(pause()?.reason, WorkPauseReason.network);
      line('⏳ still waiting on some-model — no output for 60s');
      expect(pause()?.reason, WorkPauseReason.provider);
      line('⚠️ Rate limited by the provider');
      expect(pause()?.reason, WorkPauseReason.limit);
      line('(◔_◔) pondering...');
      expect(pause(), isNull);
    });

    test('does not hide when the model is asked again', () {
      server.event('status.update', {
        'kind': 'lifecycle',
        'text': 'Retrying in 20s',
      });
      line('(◔_◔) pondering...');
      expect(pause()?.until, isNotNull);
      server.book.joinWait('');
      expect(pause()?.until, isNotNull);
    });
  });
}
