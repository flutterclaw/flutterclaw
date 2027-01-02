import 'package:fc_runtime/src/engine/silence.dart';

import 'support/engine.dart';

const String _telegram = 'telegram';

void main() {
  String named(String text) => text.replaceAll('\n', ' / ');

  group('the sign alone', () {
    for (final said in const [
      '[SILENT]',
      ' [SILENT]\n',
      '[SILENT].',
      '`[SILENT]`',
      '**[SILENT]**',
      '"[SILENT]"',
      '[silent]',
      '[ SILENT ]',
      r'\[SILENT\]',
      '[\u200bSILENT]',
      '【SILENT】',
      '[静默]',
      '```\n[SILENT]\n```',
      '```text\n[SILENT]\n```',
      'SILENT',
      'NO_REPLY',
      '*no_reply*',
      'NO REPLY',
    ]) {
      test('is silence as ${named(said)}', () {
        for (final rule in SilenceRule.values.skip(1)) {
          expect(readSilence(said, rule), (isSilent: true, text: ''));
        }
      });
    }

    test('counts letter for letter where nobody offered it', () {
      const rule = SilenceRule.exact;
      expect(readSilence(' [SILENT]\n', rule).isSilent, isTrue);
      for (final said in const [
        '`[SILENT]`',
        'NO_REPLY',
        'Write this:\n\n[SILENT]',
      ]) {
        expect(readSilence(said, rule), (isSilent: false, text: said));
      }
    });
  });

  group('no silence', () {
    for (final said in const [
      'Silent.',
      'No reply.',
      'Expected [SILENT] but found an error.',
      '[URGENT] The storm reaches the coast.',
      '[URGENT]',
      '[SILVER]',
      'Silent night is on at eight.',
      '[SLENT] is how it was written.',
      'First.\n[SILENT]\nLast.',
      '',
    ]) {
      test('is ${named(said)}', () {
        for (final rule in SilenceRule.values) {
          expect(readSilence(said, rule), (isSilent: false, text: said));
        }
      });
    }

    test('is a damaged sign where somebody waits', () {
      for (final said in const ['[SLIENT]', '[SILENT', '[SIL', '[']) {
        expect(readSilence(said, SilenceRule.chat).isSilent, isFalse);
        expect(readSilence(said, SilenceRule.unattended).isSilent, isTrue);
      }
    });
  });

  group('words beside the sign', () {
    const remark = '[SILENT] This was not for me.';
    const closed = 'Here it is.\n\n[SILENT]';

    test('are sent in a chat, without a sign that closes them', () {
      const rule = SilenceRule.chat;
      expect(readSilence(remark, rule), (isSilent: false, text: remark));
      for (final said in [
        closed,
        'Here it is.\n`[SILENT]`\n',
        'Here it is.\nNO_REPLY',
        'Here it is.\n[SILENT]\n[SILENT]',
      ]) {
        expect(readSilence(said, rule), (isSilent: false, text: 'Here it is.'));
      }
    });

    test('are a remark when they follow it in news of the background', () {
      const rule = SilenceRule.background;
      expect(readSilence(remark, rule), (
        isSilent: true,
        text: 'This was not for me.',
      ));
      // The result somebody waits for.
      expect(readSilence(closed, rule), (isSilent: false, text: 'Here it is.'));
    });

    test('are silence too when nobody watches', () {
      for (final (said, heldBack) in const [
        ('[SILENT] Nothing new today.', 'Nothing new today.'),
        ('**[SILENT]**: nothing new.', 'nothing new.'),
        ('`[SILENT]` – nothing new.', 'nothing new.'),
        ('[SILENT] -5 degrees, as before.', '-5 degrees, as before.'),
        ('[SILENT]\n\n- No changes.', '- No changes.'),
        ('NO_REPLY\nNo changes.', 'No changes.'),
        ('Nothing has changed.\n\n[SILENT]', 'Nothing has changed.'),
      ]) {
        expect(readSilence(said, SilenceRule.unattended), (
          isSilent: true,
          text: heldBack,
        ));
      }
    });

    test('are news when there are many after the sign', () {
      final report = List.filled(30, 'Rain at noon.').join(' ');
      for (final rule in const [
        SilenceRule.background,
        SilenceRule.unattended,
      ]) {
        expect(readSilence('[SILENT]\n\n$report', rule), (
          isSilent: false,
          text: report,
        ));
      }
    });

    test('are a failure when they say so', () {
      const failure = '[CRON_FAILURE] The page did not open.';
      for (final said in const [
        failure,
        '$failure\n\n[SILENT]',
        '[SILENT]\n$failure',
      ]) {
        expect(readSilence(said, SilenceRule.unattended), (
          isSilent: false,
          text: failure,
        ));
      }
    });
  });

  group('while it streams', () {
    List<String> shown(String whole, SilenceRule rule, {String before = ''}) {
      final gate = SilenceGate(rule, before: before);
      return [
        for (final letter in whole.split(''))
          if (gate.add(letter) case final now when now.isNotEmpty) now,
      ];
    }

    test('nothing is shown that is held back at the end', () {
      for (final said in const [
        '**[SILENT]**.',
        'NO_REPLY',
        '```\n[SILENT]\n```',
      ]) {
        expect(shown(said, SilenceRule.chat), isEmpty);
        expect(shown(said, SilenceRule.unattended), isEmpty);
      }
      expect(shown('[SILENT] Nothing new.', SilenceRule.unattended), isEmpty);
      expect(shown('[SLIENT]', SilenceRule.unattended), isEmpty);
    });

    test('a last line waits until it cannot be the sign', () {
      expect(shown('Yes.\n\n[SILENT]', SilenceRule.chat).join(), 'Yes.');
      expect(shown('Yes.\n\n[SILENT', SilenceRule.chat).join(), 'Yes.');
      for (final said in const [
        'Yes.\n\n[SILENT] is a word.',
        'Yes.\n[SILENT]\nLater.',
        'No, it is not.\n\n- **Silver**\n- [link](x)',
      ]) {
        expect(shown(said, SilenceRule.chat).join(), said);
      }
    });

    test('a report is shown without the sign before it', () {
      final report = List.filled(30, 'Rain at noon.').join(' ');
      expect(shown('[SILENT] $report', SilenceRule.unattended).join(), report);
    });

    test('a text that goes on is not held at its beginning', () {
      const rule = SilenceRule.chat;
      expect(shown('NO_', rule, before: 'It says ').join(), 'NO_');
      // Unless a new line begins there.
      expect(shown('NO_', rule, before: 'Yes.\n\n'), isEmpty);
      expect(shown('No, late.', rule, before: 'Yes.\n').join(), 'No, late.');
    });
  });

  group('in a group', () {
    Future<(TestEngine, TurnCompleted)> ask(
      List<ScriptedReply> replies, {
      List<FakeTool> tools = const [],
    }) async {
      final engine = TestEngine(
        tools: tools,
        llm: FakeLlm(replies: replies),
      );
      final session = await engine.newSession(
        source: _telegram,
        chatId: '-7',
        chatType: 'group',
        key: 'agent:main:$_telegram:group:-7',
      );
      final end = await engine.ask(
        session.id,
        'See you at eight',
        deliver: const DeliveryTarget(channel: _telegram, chatId: '-7'),
      );
      return (engine, end);
    }

    test('a sign that is dressed up is not sent', () async {
      final (engine, end) = await ask([FakeLlm.say('**[SILENT]**.', chunk: 2)]);
      expect(end.isSilent, isTrue);
      expect(engine.count<TextStreamed>(), 0);
      expect(engine.store.deliveries.due(engine.kernel.now), isEmpty);
      expect(engine.transcript(end.sessionId), ['user: See you at eight']);
    });

    test('an answer goes out without the sign in its last line', () async {
      final (engine, end) = await ask([
        FakeLlm.say('I will be there.\n\n[SILENT]', chunk: 2),
      ]);
      expect(end.isSilent, isFalse);
      expect(end.text, 'I will be there.');
      expect(
        engine.store.deliveries.due(engine.kernel.now).single.message.text,
        'I will be there.',
      );
      expect(engine.transcript(end.sessionId).last, endsWith('be there.'));
    });

    test('the sign is found behind a connection that broke', () async {
      for (final (rest, whole) in const [
        ('Bring the keys.\n[SILENT]', 'I am there.\n\nBring the keys.'),
        ('[SILENT]', 'I am there.'),
      ]) {
        final (engine, end) = await ask([
          FakeLlm.fail(LlmFailure.network, partial: 'I am there.\n\n'),
          FakeLlm.say(rest, chunk: 2),
        ]);
        expect(end.isSilent, isFalse);
        expect(end.text.trimRight(), whole);
        final shown = engine.events.whereType<TextStreamed>();
        expect(shown.map((event) => event.text).join().trimRight(), whole);
      }
    });

    test('files that were handed over are sent without words', () async {
      const file = MediaPart(
        mimeType: 'application/pdf',
        blob: BlobRef(path: '/data/blobs/b1', sha256: 'b1', bytes: 9),
      );
      final handOver = FakeTool(
        'hand_over',
        handler: (_, _) async =>
            const ToolResult(text: 'ok', media: [file], isForUser: true),
      );
      final (engine, end) = await ask(
        [FakeLlm.callTool('hand_over', {}, id: 'a'), FakeLlm.say('[SILENT]')],
        tools: [handOver],
      );
      expect(end.isSilent, isTrue);
      final sent = engine.store.deliveries.due(engine.kernel.now).single;
      expect(sent.message.text, isEmpty);
      expect(sent.message.media, hasLength(1));
    });
  });

  test('a remark about news of the background is for nobody', () async {
    final engine = TestEngine(
      llm: FakeLlm(replies: [FakeLlm.say('[SILENT] They know.', chunk: 3)]),
    );
    final session = await engine.newSession();
    final end = await engine.ask(session.id, 'It has ended.', isHidden: true);
    expect(end.isSilent, isTrue);
    expect(engine.count<TextStreamed>(), 0);
    expect(engine.transcript(session.id), isEmpty);
  });
}
