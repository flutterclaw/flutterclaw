import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:test/test.dart';

import '../support/json_schema.dart';

void main() {
  final contract = HermesContract.instance;
  final recorded = [
    for (final line in File('test/fixtures/events.jsonl').readAsLinesSync())
      ?tryDecodeJsonObject(line),
  ];

  HermesEvent decode(String type, JsonMap payload) =>
      HermesEvent.decode(type, payload, sessionId: 's1');

  test('decodes every recorded event', () {
    expect(recorded, hasLength(greaterThan(30)));
    for (final params in recorded) {
      final frame = HermesFrame.decode(params)!;
      expect(frame.event, isNot(isA<UnknownEvent>()), reason: frame.type);
      expect(frame.sequence, params['seq'], reason: frame.type);
    }
  });

  test('knows every event of the published contract', () {
    expect(contract.eventNames, hasLength(86));
    for (final name in contract.eventNames) {
      for (final isFull in [false, true]) {
        final payload = asJsonMap(contract.event(name).sample(isFull: isFull))!;
        expect(
          decode(name, payload),
          isNot(isA<UnknownEvent>()),
          reason: '$name $payload',
        );
      }
    }
  });

  test('a field of another type never throws', () {
    const wrong = <Object?>[
      null,
      42,
      -1.5,
      true,
      'text',
      <Object?>[1, 'a', null],
      <String, Object?>{'x': 1},
    ];
    for (final name in contract.eventNames) {
      final payload = asJsonMap(contract.event(name).sample(isFull: true))!;
      for (final field in payload.keys) {
        for (final value in wrong) {
          expect(
            () => decode(name, {...payload, field: value}),
            returnsNormally,
            reason: '$name.$field = $value',
          );
        }
      }
    }
  });

  test('an unknown event keeps its raw payload', () {
    final event = decode('future.thing', {'a': 1});
    expect(
      event,
      isA<UnknownEvent>().having((e) => e.type, 'type', 'future.thing').having(
        (e) => e.payload,
        'payload',
        {'a': 1},
      ),
    );
  });

  test('an event without its essential field is unknown, not wrong', () {
    expect(decode('tool.start', {}), isA<UnknownEvent>());
    expect(decode('approval.request', {'command': 'ls'}), isA<UnknownEvent>());
  });

  test('a frame without a type is no event', () {
    expect(HermesFrame.decode(const {'payload': <String, Object?>{}}), isNull);
  });

  group('the end of a turn', () {
    TurnStatus status(JsonMap payload) =>
        (decode('message.complete', payload) as MessageCompleteEvent).status;

    test('is read from the status of the older protocol', () {
      expect(status({'status': 'interrupted'}), TurnStatus.interrupted);
      expect(status({'status': 'error'}), TurnStatus.error);
      expect(status({'status': 'complete'}), TurnStatus.complete);
    });

    test('is read from the outcome of the current one', () {
      expect(status({'outcome': 'completed'}), TurnStatus.complete);
      expect(status({'outcome': 'cancelled'}), TurnStatus.interrupted);
      expect(status({'outcome': 'failed'}), TurnStatus.error);
    });

    test('tells whether its text was shown before', () {
      final repeated = decode('message.complete', {
        'text': 'Done.',
        'response_previewed': true,
        'response_reused': true,
      }) as MessageCompleteEvent;
      expect(repeated.wasPreviewed, isTrue);
      expect(repeated.wasReused, isTrue);
      final other =
          decode('message.complete', {'text': 'Done.'}) as MessageCompleteEvent;
      expect(other.wasPreviewed, isNull);
      expect(other.wasReused, isNull);
    });

    test('has the footer beside the answer and not in it', () {
      const footer = 'opus · 5% · ~/work';
      MessageCompleteEvent end(JsonMap payload) =>
          decode('message.complete', payload) as MessageCompleteEvent;
      final told = end({
        'text': 'Done.\n\n$footer',
        'content': 'Done.\n\n$footer',
        'runtime_footer': footer,
      });
      expect(told.text, 'Done.');
      expect(told.runtimeFooter, footer);
      // An older server says only the text, and that is what its row has too.
      final old = end({'text': 'Done.\n\n$footer', 'runtime_footer': null});
      expect(old.text, 'Done.\n\n$footer');
      expect(old.runtimeFooter, isNull);
    });

    test('is a failure if only an error tells', () {
      expect(status({'error': 'no credit'}), TurnStatus.error);
      expect(status({}), TurnStatus.complete);
    });
  });

  test('session times are epoch seconds', () {
    final row = HermesSessionRow.fromJson({
      'id': 's',
      'started_at': 1735689600.5,
      'pinned': 1,
    });
    expect(row.startedAt, DateTime.utc(2025, 1, 1, 0, 0, 0, 500));
    expect(row.lastActiveAt, row.startedAt);
    expect(row.isPinned, isTrue);
  });

  test('a recommended choice loses its mark', () {
    final question = ClarifyQuestion.fromJson({
      'qid': 'q',
      'question': 'Which?',
      'choices': ['Tea (Recommended)', 'Coffee'],
    });
    expect(question.choices.first.value, 'Tea');
    expect(question.choices.first.isRecommended, isTrue);
    expect(question.choices.last.isRecommended, isFalse);
  });

  test('an approval without choices offers what its flags allow', () {
    List<ApprovalChoice> choices(JsonMap json) => ApprovalPrompt.fromJson({
      'prompt_id': 'p',
      ...json,
    }, sessionId: 's').choices;
    expect(choices({}), isNot(contains(ApprovalChoice.always)));
    expect(choices({'allow_permanent': true}), ApprovalChoice.values);
    expect(choices({'allow_session': false}), [
      ApprovalChoice.once,
      ApprovalChoice.deny,
    ]);
  });

  test('a chat runs no turn when its server says so', () {
    bool runs(JsonMap row) =>
        HermesSessionRow.fromJson({'id': 's', ...row}).isRunning;
    expect(runs({'turn_started_at': 1735689600}), isTrue);
    // The clock of a process that died.
    expect(runs({'turn_started_at': 1735689600, 'is_running': false}), isFalse);
    expect(runs({'turn_started_at': null, 'is_running': true}), isTrue);
  });
}
