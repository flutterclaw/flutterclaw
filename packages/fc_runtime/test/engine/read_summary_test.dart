import 'package:fc_runtime/src/engine/read_summary.dart';

import 'support/engine.dart';
import 'support/long_chats.dart';

String? _read(
  String text, {
  LlmFinish finish = LlmFinish.stop,
  bool isLoop = false,
}) => readSummary(
  LlmCompleted(
    message: LlmMessage.assistant(text),
    finish: finish,
    usage: const LlmUsage(),
    model: const ModelRef('test', 'model'),
    isLoop: isLoop,
  ),
);

void main() {
  test('headings count however they are written, and become the usual '
      'ones', () {
    for (final text in [
      '## Goal\nA trip.\n\n## Done\n1. Called',
      '### Goal\nA trip.\n\n# Done\n1. Called',
      '**Goal**\nA trip.\n\n**Done:**\n1. Called',
      '**Goal**:\nA trip.\n\n**Done**\n1. Called\n',
    ]) {
      expect(_read(text), '## Goal\nA trip.\n\n## Done\n1. Called');
    }
    // What is right already stays as it is, whatever stands below it.
    const nested = '## Done\n### Calls\n**Aurora**\nbooked';
    expect(_read(nested), nested);
  });

  test('a comment in a program is no heading', () {
    const code = '```sh\n# install\nmake\n```';
    expect(_read(code), isNull);
    expect(
      _read('### Files\n$code\n### Goal\nIt.'),
      '## Files\n$code\n## Goal\nIt.',
    );
  });

  test('without a heading it has to be long', () {
    final plain = 'The user wants to go to Lisbon. ' * 15;
    expect(_read(plain), plain.trim());
    expect(_read(plain, finish: LlmFinish.length), isNull);
    for (final reply in [
      '',
      '  ',
      'Sure, how can I help?',
      'I am **sorry**, I cannot help with that.',
    ]) {
      expect(_read(reply), isNull, reason: reply);
    }
  });

  test('an answer that only repeats itself is none, whatever its headings', () {
    final loop = '## Goal\nA trip.\n' * 40;
    expect(_read(loop, finish: LlmFinish.length), isNotNull);
    expect(_read(loop, finish: LlmFinish.length, isLoop: true), isNull);
  });

  test('an answer that was cut off needs most of its parts', () {
    const part = '### Part\nSomething.\n';
    expect(_read(part * 3, finish: LlmFinish.length), isNull);
    expect(_read(part * 4, finish: LlmFinish.length), contains('## Part'));
  });

  test('the chat keeps such a summary, and the model is asked again the next '
      'time', () async {
    final engine = engineOf(
      summary: FakeLlm.say('**Goal**\nBook the hotel Aurora.'),
    );
    final session = await engine.newSession();
    engine.talk(session.id, 26);
    for (final count in [1, 2]) {
      await engine.ask(session.id, 'And now?');
      expect(engine.summaries, count);
      expect(
        engine.lastMessages.first,
        contains('## Goal\nBook the hotel Aurora.'),
      );
      engine.talk(session.id, 26);
    }
  });
}
