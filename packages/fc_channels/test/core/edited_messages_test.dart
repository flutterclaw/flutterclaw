import 'dart:async';

import 'package:fc_channels/fc_channels.dart';
import 'package:fc_channels/testing.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'support/bench.dart';
import 'support/light.dart';

const String _eight = 'Remind me at 8 to call Anna';
const String _nine = 'Remind me at 9 to call Anna';

/// Somebody corrects a message by changing it where it stands.
void main() {
  Future<Bench> open({FakeHost? host, Clock clock = const SystemClock()}) =>
      Bench.open(
        host: host,
        clock: clock,
        rules: {
          'groups': {
            'g': {'enabled': true},
          },
        },
      );

  MessageEdited edit(
    String text, {
    String id = 'e1:u2',
    String of = 'e1',
    String from = 'ana',
    String? group,
    DateTime? at,
    bool isForUs = true,
  }) => MessageEdited(
    id: id,
    chat: FakeChannel.chat(from: from, group: group),
    sender: SenderRef(id: from, name: 'Name of $from'),
    at: at ?? DateTime.now().toUtc(),
    originalId: of,
    messageId: of,
    text: text,
    isForUs: isForUs,
  );

  String asked(LlmRequest request) => request.messages.last.text;

  Future<void> idle(Bench bench) async {
    await pumpEventQueue();
    await bench.until(
      () =>
          bench.phone.runtime.sessions.active.isEmpty &&
          bench.phone.runtime.deliveries.open.isEmpty,
    );
  }

  Future<Bench> answered({Clock clock = const SystemClock()}) async {
    final bench = await open(clock: clock);
    await bench.channel.receive(_eight, id: 'e1', at: clock.now());
    await bench.sent(1);
    await idle(bench);
    return bench;
  }

  test('what was answered is asked again with both, once', () async {
    final bench = await answered();
    await bench.channel.deliver(edit(_nine));
    await bench.sent(2);
    await bench.channel.deliver(edit(_nine));
    // The same words come again when a link got its preview.
    await bench.channel.deliver(edit(_nine, id: 'e1:u3'));
    await idle(bench);
    expect(bench.phone.model.requests, hasLength(2));
    final told = asked(bench.phone.model.requests.last);
    expect(told, contains('is no second request'));
    expect(told, contains('Before, it said:\n  $_eight'));
    expect(told, endsWith('\n$_nine'));
    final session = bench.phone.runtime.sessions
        .list(const SessionQuery())
        .sessions
        .single;
    final shown = bench.phone.runtime.sessions.snapshot(session.id).messages!;
    expect(shown.map((message) => message.text), contains(_nine));
  });

  test('the turn that works on it reads a note', () async {
    final reached = Completer<void>();
    final gate = Completer<void>();
    final host = FakeHost(tools: [_reminder]);
    host.tools.handler = (_) async {
      reached.complete();
      await gate.future;
      return const ToolResult(text: 'Done.');
    };
    final bench = await open(host: host);
    bench.phone.model
      ..calls('remind')
      ..says('At 9 then.');
    await bench.channel.receive(_eight, id: 'e1');
    await reached.future;
    await bench.channel.deliver(edit(_nine));
    await bench.channel.deliver(edit(_nine));
    gate.complete();
    await idle(bench);
    expect(bench.phone.model.requests, hasLength(2));
    final told = asked(bench.phone.model.requests.last);
    expect(told, startsWith('[OUT-OF-BAND USER MESSAGE'));
    expect(told, contains('Before, it said:\n  $_eight\n$_nine\n'));
    expect(bench.texts, ['At 9 then.']);
  });

  test('what still waits for more is changed in its place', () async {
    final bench = await open();
    await Future.wait([
      bench.channel.receive(_eight, id: 'e1'),
      bench.channel.deliver(edit(_nine)),
    ]);
    await bench.sent(1);
    await idle(bench);
    final told = asked(bench.phone.model.requests.single);
    expect(told, endsWith('\n$_nine'));
    expect(told, isNot(contains(_eight)));
  });

  test('what waits behind a turn is answered with its correction', () async {
    final bench = await open();
    final gate = bench.phone.model.waits(first: 'One ', then: 'moment.');
    await bench.channel.receive('First');
    await gate.reached;
    await bench.channel.receive(_eight, id: 'm2', files: [_file]);
    await bench.channel.deliver(edit(_nine, of: 'm2'));
    gate.open();
    await bench.sent(2);
    await idle(bench);
    expect(bench.phone.model.requests, hasLength(2));
    final told = asked(bench.phone.model.requests.last);
    expect(told, contains('Before, it said:\n  $_eight'));
    expect(told, endsWith('$_eight\n\n$_nine'));
  });

  test('is not lost when its sender goes on writing', () async {
    final bench = await open();
    final reached = Completer<void>();
    final gate = Completer<void>();
    final slow = IncomingFile(
      name: 'anna.txt',
      mimeType: 'text/plain',
      open: (_) async* {
        reached.complete();
        await gate.future;
        yield 'Anna'.codeUnits;
      },
    );
    final first = bench.channel.receive(_eight, id: 'e1', files: [slow]);
    await reached.future;
    final rest = [
      bench.channel.deliver(edit(_nine)),
      // The same words twice, as when a link in them gets its preview.
      bench.channel.deliver(edit(_nine, id: 'e1:u3')),
      bench.channel.receive('Thank you', id: 'm2'),
    ];
    await pumpEventQueue();
    gate.complete();
    await Future.wait([first, ...rest]);
    await idle(bench);
    final told = bench.phone.model.requests
        .expand((request) => request.messages)
        .map((message) => message.text)
        .join('\n');
    expect(told, contains('Before, it said:\n  $_eight'));
    expect(told, contains(_nine));
    expect(told, contains('Thank you'));
  });

  test('is known after a restart, and not answered twice', () async {
    final bench = await answered();
    await bench.crash();
    await bench.channel.deliver(edit(_nine));
    await bench.sent(2);
    await idle(bench);
    await bench.crash();
    await bench.channel.deliver(edit(_nine));
    await idle(bench);
    expect(bench.phone.model.requests, hasLength(2));
    expect(
      asked(bench.phone.model.requests.last),
      contains('Before, it said:\n  $_eight'),
    );
  });

  test('only the last message can be corrected', () async {
    final bench = await answered();
    await bench.channel.receive('Thank you', id: 'm2');
    await bench.sent(2);
    await bench.channel.deliver(edit(_nine));
    await bench.channel.deliver(edit(_nine, id: 'e9:u4', of: 'e9'));
    await idle(bench);
    expect(bench.phone.model.requests, hasLength(2));
  });

  test('an answered message cannot be corrected for ever', () async {
    final clock = ManualClock(DateTime.utc(2027, 1, 2, 9));
    final bench = await answered(clock: clock);
    clock.advance(const Duration(minutes: 20));
    await bench.channel.deliver(edit(_nine, at: clock.now()));
    await idle(bench);
    expect(bench.phone.model.requests, hasLength(1));
  });

  test('a command does not run again', () async {
    final bench = await open();
    await bench.channel.receive('/whoami', id: 'e1');
    await bench.sent(1);
    await bench.channel.deliver(edit('/whoami now'));
    await bench.channel.deliver(edit('And the weather?', id: 'e1:u3'));
    await idle(bench);
    expect(bench.texts, hasLength(1));
    expect(bench.phone.model.requests, isEmpty);
  });

  test('a message that becomes a command runs once', () async {
    final bench = await open();
    await bench.channel.receive('whoami', id: 'e1');
    await bench.sent(1);
    await idle(bench);
    await bench.channel.deliver(edit('/whoami'));
    await bench.sent(2);
    await bench.channel.deliver(edit('/whoami please', id: 'e1:u3'));
    await idle(bench);
    expect(bench.phone.model.requests, hasLength(1));
    expect(bench.texts, hasLength(2));
  });

  test('is no answer to what the agent wants to do', () async {
    final bench = await open(host: FakeHost(tools: [lightTool]));
    bench.phone.model
      ..calls('flash')
      ..says('Done.');
    await bench.channel.receive('Light!', id: 'e1', from: 'me');
    await bench.until(
      () => bench.channel.sent.length + bench.channel.questions.length == 1,
    );
    await bench.channel.deliver(edit('Yes', from: 'me'));
    await pumpEventQueue();
    expect(bench.phone.runtime.interactions.open(), hasLength(1));
    expect(bench.phone.host.tools.calls, isEmpty);
  });

  test('in a group it has to address the agent', () async {
    final bench = await open();
    await bench.channel.receive(_eight, id: 'e1', group: 'g');
    await bench.sent(1);
    await idle(bench);
    await bench.channel.deliver(edit(_nine, group: 'g', isForUs: false));
    await idle(bench);
    expect(bench.phone.model.requests, hasLength(1));
    await bench.channel.deliver(edit(_nine, id: 'e1:u3', group: 'g'));
    await bench.sent(2);
    final told = asked(bench.phone.model.requests.last);
    final [before, block] = told.split('<untrusted_tool_result');
    expect(before, isNot(contains(_eight)));
    expect(block, contains('Before, it said:\n  $_eight'));
  });

  test('a stranger who changes a message asks for nothing', () async {
    final bench = await open();
    await bench.channel.deliver(edit(_nine, from: 'eve'));
    await idle(bench);
    expect(bench.phone.model.requests, isEmpty);
    expect(bench.hub.requests, isEmpty);
  });
}

const HostTool _reminder = HostTool(
  descriptor: ToolDescriptor(
    name: 'remind',
    description: 'Reminds.',
    parameters: {'type': 'object'},
    risk: ToolRisk.read,
    toolset: 'device',
  ),
);

final IncomingFile _file = IncomingFile(
  name: 'anna.txt',
  mimeType: 'text/plain',
  open: (_) => Stream.value('Anna'.codeUnits),
);
