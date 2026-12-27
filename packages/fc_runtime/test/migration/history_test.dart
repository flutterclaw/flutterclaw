import 'package:fc_llm/fc_llm.dart';
import 'package:test/test.dart';

import 'legacy_home.dart';
import 'support.dart';

void main() {
  late UpdatedPhone phone;
  late LegacyHome old;

  setUp(() {
    phone = UpdatedPhone();
    old = phone.legacy;
    old.config(const {});
  });

  test('what was taken back is gone, whatever came after it', () async {
    old.transcript('webchat:default')
      ..user('One')
      ..assistant('1')
      ..user('Two')
      ..assistant('2')
      ..rewind(left: 2, removed: 2)
      ..user('Three')
      ..assistant('3')
      ..user('Four')
      ..assistant('4')
      ..rewind(left: 2, removed: 4)
      ..user('Five');
    final runtime = await phone.update();
    final session = sessionsOf(runtime).single;
    expect(transcriptOf(runtime, session.id), [
      'user: One',
      'assistant: 1',
      'user: Five',
    ]);
    expect(session.messageCount, 3);
  });

  // Version 1 read the file again when it started and after each summary. That
  // brought back what had been taken back, and its numbers count that too.
  group('only what version 1 removed is gone', () {
    Future<List<String>> migrated() async {
      final runtime = await phone.update();
      return transcriptOf(runtime, sessionsOf(runtime).single.id);
    }

    test('when it was started again before', () async {
      old.transcript('webchat:default')
        ..user('One')
        ..assistant('1')
        ..user('Two')
        ..assistant('2')
        ..rewind(left: 2, removed: 2)
        ..user('Three')
        ..assistant('3')
        // Started again: it has "One" and "1" in memory.
        ..user('Four')
        ..assistant('4')
        ..rewind(left: 0, removed: 4)
        ..user('Five');
      expect(await migrated(), ['user: Three', 'assistant: 3', 'user: Five']);
    });

    test('when it wrote a summary before', () async {
      final chat = old.transcript('webchat:default')
        ..user('One')
        ..assistant('1')
        ..user('Two')
        ..assistant('2')
        ..user('Three')
        ..assistant('3');
      final wrong = chat.user('Four');
      chat
        ..assistant('4')
        ..rewind(left: 4, removed: 4)
        // It has the summary, "Four" and "4" in memory.
        ..compaction('They counted.', firstKept: wrong)
        ..rewind(left: 1, removed: 2)
        ..user('Five');
      expect(await migrated(), [
        'user: One',
        'assistant: 1',
        'compaction: They counted.',
        'user: Two',
        'assistant: 2',
        'user: Five',
      ]);
    });

    test('and always a whole exchange', () async {
      old.transcript('webchat:default')
        ..user('One')
        ..assistant('1')
        ..rewind(left: 0, removed: 2)
        ..user('Read')
        ..call('c1', 'read_file', {'path': 'a'}, 'text of a')
        ..assistant('Done')
        ..user('Two')
        ..assistant('2')
        ..rewind(left: 4, removed: 2)
        // Started again: it has "One", "1", "Read" and the call in memory, but
        // not the result.
        ..user('Three')
        ..assistant('3')
        ..rewind(left: 2, removed: 4)
        ..user('Four');
      expect(await migrated(), ['user: Four']);
    });
  });

  test('counts that do not fit take back at most one exchange', () async {
    old.transcript('webchat:default')
      ..user('One')
      ..assistant('1')
      ..user('Two')
      ..assistant('2')
      ..rewind(left: 90, removed: 91)
      ..user('Three');
    final runtime = await phone.update();
    expect(
      transcriptOf(runtime, sessionsOf(runtime).single.id).last,
      'user: Three',
    );
    expect(
      transcriptOf(runtime, sessionsOf(runtime).single.id),
      contains('user: One'),
    );
  });

  test('no number in a damaged entry stops the migration', () async {
    const most = 0x7fffffffffffffff;
    const odd = [null, -most - 1, -1, 0, 1, 2, 1 << 40, most, 1.5, 'x'];
    var chats = 0;
    for (final left in odd) {
      final chat = old.transcript('webchat:${++chats}');
      for (final removed in odd) {
        chat
          ..user('Before')
          ..assistant('Answer')
          ..line({
            'type': 'rewind',
            'cutoffMessageCount': left,
            'removedCount': removed,
          })
          ..compaction('Summary.', firstKept: '${chat.id}-entry-1')
          ..user('Between')
          ..line({
            'type': 'rewind',
            'cutoffMessageCount': removed,
            'removedCount': left,
          });
      }
      chat.user('After');
    }
    expect((await phone.migrate())!.notices, isEmpty);
    final runtime = await phone.open();
    expect(sessionsOf(runtime), hasLength(chats));
    for (final session in sessionsOf(runtime)) {
      expect(transcriptOf(runtime, session.id).last, 'user: After');
      final shown = transcriptOf(
        runtime,
        session.id,
      ).where((line) => !line.startsWith('compaction'));
      expect(session.messageCount, shown.length);
    }
  });

  test('a chat stays when everything in it was taken back', () async {
    final chat = old.transcript('webchat:default')
      ..user('One')
      ..assistant('1')
      ..rewind(left: 0, removed: 2);
    old.index([chat.entry('webchat:default', title: 'Counting')]);
    final runtime = await phone.update();
    final session = sessionsOf(runtime).single;
    expect(transcriptOf(runtime, session.id), isEmpty);
    expect(session.title, 'Counting');
    expect(session.messageCount, 0);
    expect(session.preview, isEmpty);
    expect(session.isUnread, isFalse);
  });

  test('a summary stays when the messages it was about are lost', () async {
    old.transcript('webchat:default')
      ..rewind(left: 2, removed: 2)
      ..compaction('They counted.', firstKept: 'lost');
    final runtime = await phone.update();
    expect(transcriptOf(runtime, sessionsOf(runtime).single.id), [
      'compaction: They counted.',
    ]);
  });

  test('a summary stands for what it replaced, which stays readable', () async {
    final chat = old.transcript('webchat:default')
      ..user('One')
      ..assistant('1');
    final kept = chat.user('Two');
    chat
      ..assistant('2')
      ..compaction('They counted.', firstKept: kept)
      ..user('Three')
      ..assistant('3');
    final runtime = await phone.update();
    final session = sessionsOf(runtime).single;
    expect(transcriptOf(runtime, session.id), [
      'user: One',
      'assistant: 1',
      'compaction: They counted.',
      'user: Two',
      'assistant: 2',
      'user: Three',
      'assistant: 3',
    ]);
    expect(session.messageCount, 6);

    phone.model.says('4');
    await ask(runtime, session.id, 'Four');
    final texts = textsOf(phone.model.requests.single.messages);
    expect(texts.first, contains('They counted.'));
    expect(texts, isNot(contains('One')));
    expect(texts.skip(1), ['Two', '2', 'Three', '3', contains('Four')]);
  });

  test('a second summary replaces the first', () async {
    final chat = old.transcript('webchat:default')
      ..user('One')
      ..assistant('1');
    final kept = chat.user('Two');
    chat
      ..assistant('2')
      ..compaction('First.', firstKept: kept)
      ..compaction('Second.', firstKept: kept)
      ..compaction('Third.', firstKept: 'unknown')
      ..user('Three');
    final runtime = await phone.update();
    phone.model.says('3');
    await ask(runtime, sessionsOf(runtime).single.id, 'Four');
    final texts = textsOf(phone.model.requests.single.messages);
    expect(texts, [contains('Third.'), 'Three', contains('Four')]);
  });

  test('a summary never separates a result from its call', () async {
    final chat = old.transcript('webchat:default')
      ..user('Read')
      ..call('c1', 'read_file', {'path': 'a'}, 'text of a');
    chat
      ..assistant('Done')
      ..compaction('Read a file.', firstKept: '${chat.id}-entry-3');
    final runtime = await phone.update();
    phone.model.says('ok');
    await ask(runtime, sessionsOf(runtime).single.id, 'More');
    expect(
      phone.model.requests.single.messages
          .map((message) => message.role)
          .take(3),
      [LlmRole.user, LlmRole.assistant, LlmRole.tool],
    );
  });
}
