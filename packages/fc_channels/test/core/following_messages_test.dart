import 'dart:convert';

import 'package:fc_channels/fc_channels.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'support/bench.dart';

/// The last thing the model was told.
String _asked(LlmRequest request) => request.messages.last.parts
    .whereType<TextPart>()
    .map((part) => part.text)
    .join('\n');

void main() {
  test('what somebody writes during a turn gets one answer', () async {
    final bench = await Bench.open();
    final gate = bench.phone.model.waits(first: 'One ', then: 'moment.');
    bench.phone.model.says('All three then.');
    await bench.channel.receive('Buy bread');
    await gate.reached;
    await bench.channel.receive('and milk', id: 'e2');
    await bench.channel.receive('no, two of them', id: 'e3');
    await bench.channel.receive('', id: 'e4', files: [_list]);
    gate.open();
    await bench.sent(2);
    await bench.until(() => bench.phone.runtime.sessions.active.isEmpty);

    expect(bench.texts, ['One moment.', 'All three then.']);
    expect(bench.phone.model.requests, hasLength(2));
    final asked = _asked(bench.phone.model.requests.last);
    expect(asked, contains('and milk\n\nno, two of them'));
    expect('Sender: '.allMatches(asked), hasLength(1));
    expect(asked, contains('list.txt'));

    // Each of them counts as handled, also when the messenger repeats it.
    await bench.channel.receive('no, two of them', id: 'e3');
    await pumpEventQueue();
    expect(bench.phone.model.requests, hasLength(2));
  });

  test('two people are answered one after the other', () async {
    final bench = await Bench.open(
      rules: {
        'groups': {
          'g': {'enabled': true},
        },
      },
    );
    final gate = bench.phone.model.waits(first: 'One ', then: 'moment.');
    bench.phone.model
      ..says('To Ana.')
      ..says('To Ben.');
    await bench.channel.receive('First', group: 'g');
    await gate.reached;
    await bench.channel.receive('Second', group: 'g');
    await bench.channel.receive('Third', from: 'ben', group: 'g');
    gate.open();
    await bench.sent(3);
    expect(bench.texts, ['One moment.', 'To Ana.', 'To Ben.']);
  });

  test('what was put together goes on after a crash as one', () async {
    final bench = await Bench.open();
    final gate = bench.phone.model.waits(first: 'One ', then: 'moment.');
    final second = bench.phone.model.waits(first: 'All ', then: 'three.');
    await bench.channel.receive('Buy bread');
    await gate.reached;
    await bench.channel.receive('and milk', id: 'e2');
    await bench.channel.receive('and eggs', id: 'e3');
    gate.open();
    await second.reached;
    bench.phone.model.says('Milk and eggs.');
    await bench.crash();
    await bench.until(() => bench.texts.contains('Milk and eggs.'));
    expect(
      _asked(bench.phone.model.requests.last),
      allOf(contains('and milk'), contains('and eggs')),
    );
    await bench.until(() => bench.phone.runtime.sessions.active.isEmpty);
    expect(bench.phone.model.requests, hasLength(3));
  });

  group('what was written while the phone was away', () {
    final now = DateTime.utc(2027, 1, 2, 17, 10);
    DateTime ago({int hours = 0, int minutes = 0}) =>
        now.subtract(Duration(hours: hours, minutes: minutes));

    Future<(Bench, String)> arrives(
      List<(String, DateTime, QuotedMessage?)> messages, {
      String from = 'me',
      String? group,
    }) async {
      final bench = await Bench.open(
        clock: ManualClock(now),
        rules: {
          'groups': {
            'g': {'enabled': true},
          },
        },
      );
      bench.phone.host.status = const DeviceStatus(
        deviceName: 'Test phone',
        timeZone: 'Europe/Paris',
      );
      await Future.wait([
        for (final (text, at, quoted) in messages)
          bench.channel.receive(
            text,
            from: from,
            group: group,
            at: at,
            quoted: quoted,
          ),
      ]);
      await bench.sent(1);
      return (bench, _asked(bench.phone.model.requests.single));
    }

    test('keeps each question with its answer, and each time', () async {
      final (bench, asked) = await arrives([
        ('Yes', ago(hours: 5), _train),
        ('No, never', ago(hours: 4), _backups),
        ('Remind me in 20 minutes', ago(hours: 3), null),
      ]);
      expect(
        asked,
        contains(
          'Message 1, which begins with "Yes", answers a message of yours:\n'
          '  Shall I book the train?',
        ),
      );
      expect(
        asked,
        contains(
          'Message 2, which begins with "No, never", answers a message of '
          'yours:\n  Shall I delete the old backups?',
        ),
      );
      expect(
        asked,
        contains(
          'Message 3, which begins with "Remind me in 20 minutes", was written '
          'at 15:10 on 2027-01-02 (Europe/Paris), 3 hours before it reached '
          'you.',
        ),
      );
      expect(asked, contains('"Yes", was written at 13:10'));
      expect('count from then'.allMatches(asked), hasLength(1));
      // People see only what they wrote.
      final session = bench.phone.runtime.sessions
          .list(const SessionQuery())
          .sessions
          .single;
      final shown = bench.phone.runtime.sessions.snapshot(session.id);
      expect(
        shown.messages!.first.text,
        'Yes\nNo, never\nRemind me in 20 minutes',
      );
    });

    test('says once when a single message was written', () async {
      final (_, asked) = await arrives([
        ('In 20 minutes', ago(hours: 3), null),
      ]);
      expect(asked, contains('\nIt was written at 15:10 on 2027-01-02'));
    });

    test('does not repeat the time of what was written together', () async {
      final (_, asked) = await arrives([
        ('Buy bread', ago(hours: 3), null),
        ('and milk', ago(hours: 2, minutes: 58), null),
        ('Hello?', now, null),
      ]);
      expect('was written at'.allMatches(asked), hasLength(2));
      expect(asked, contains('"Hello?", was written at 18:10'));
    });

    test('says nothing of the time when all is fresh or in a group', () async {
      final (_, fresh) = await arrives([
        ('Buy bread', ago(minutes: 9), null),
        // The clock of a service can be ahead.
        ('and milk', now.add(const Duration(minutes: 20)), null),
      ]);
      expect(fresh, isNot(contains('was written at')));
      final (_, group) = await arrives(
        [('Buy bread', ago(minutes: 50), null)],
        from: 'ana',
        group: 'g',
      );
      expect(group, isNot(contains('was written at')));
    });
  });

  test('answers that wait behind a turn keep their questions', () async {
    final bench = await Bench.open();
    final gate = bench.phone.model.waits(first: 'One ', then: 'moment.');
    await bench.channel.receive('Buy bread');
    await gate.reached;
    await bench.channel.receive('Yes', id: 'e2', quoted: _train);
    await bench.channel.receive('Yes', id: 'e3', quoted: _backups);
    gate.open();
    await bench.sent(2);
    final asked = _asked(bench.phone.model.requests.last);
    final [_, first, second] = asked.split(RegExp(r'About part \d of 2'));
    expect(first, startsWith(', which begins with "Yes":\n'));
    expect(first, contains('Shall I book the train?'));
    expect(second, contains('Shall I delete the old backups?'));
    expect(second, endsWith('Yes\n\nYes'));
  });

  test('a note to a running turn does not hide that it is old', () async {
    final bench = await Bench.open();
    final gate = bench.phone.model.waits(first: 'One ', then: 'moment.');
    await bench.channel.receive('Buy bread');
    await gate.reached;
    await bench.channel.receive(
      'Remind me in 20 minutes',
      at: DateTime.now().toUtc().subtract(const Duration(hours: 3)),
    );
    gate.open();
    await bench.sent(2);
    expect(
      _asked(bench.phone.model.requests.last),
      allOf(contains('It was written at'), endsWith('Remind me in 20 minutes')),
    );
  });
}

const QuotedMessage _train = QuotedMessage(
  id: 'q1',
  text: 'Shall I book the train?',
  isOurs: true,
);
const QuotedMessage _backups = QuotedMessage(
  id: 'q2',
  text: 'Shall I delete the old backups?',
  isOurs: true,
);

final IncomingFile _list = IncomingFile(
  name: 'list.txt',
  mimeType: 'text/plain',
  open: (_) => Stream.value(utf8.encode('eggs')),
);
