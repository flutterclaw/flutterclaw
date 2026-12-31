import 'package:fc_client/fc_client.dart' show Trouble, TroubleKind;
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_native/fc_native.dart';
import 'package:fc_native/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/host/built_in/phone_built_in.dart';

void main() {
  late FakeBuiltIn phone;
  late PhoneBuiltIn model;
  late int changes;

  setUp(() {
    phone = FakeBuiltIn();
    changes = 0;
    model = PhoneBuiltIn(phone, isAndroid: true)..onChanged = () => changes++;
    addTearDown(model.close);
  });

  BuiltInStatus now(BuiltInReadiness readiness) =>
      BuiltInStatus(readiness: readiness, contextWindow: 0, takesTools: false);

  const question = PhoneModelRequest(
    model: ModelRef(phoneProviderId, 'gemini-nano'),
    system: 'Be kind.',
    turns: [
      PhoneModelTurn(LlmRole.user, 'Tea?'),
      PhoneModelTurn(
        LlmRole.assistant,
        '',
        calls: [PhoneModelCall(id: 'c', name: 'notify', argumentsJson: '{}')],
      ),
      PhoneModelTurn(LlmRole.tool, 'done', callId: 'c', toolName: 'notify'),
    ],
    tools: [
      PhoneModelTool(name: 'notify', description: 'x', parametersJson: '{}'),
    ],
  );

  Matcher fails(LlmFailure failure, [String? code]) => emitsError(
    isA<LlmException>()
        .having((error) => error.failure, 'failure', failure)
        .having((error) => error.code, 'code', code),
  );

  test('tells when it is another one, and nothing in between', () async {
    await model.review();
    expect(model.state, isNull);
    expect(changes, 0);
    phone.now = now(BuiltInReadiness.missing);
    await [model.review(), model.review()].wait;
    expect(phone.asked, 2);
    expect(model.state!.name, 'Gemini Nano');
    expect(model.state!.readiness, PhoneModelReadiness.missing);
    expect(model.state!.contextWindow, 4000);
    await model.review();
    expect(changes, 1);
  });

  test('looks again before it says that there is none', () async {
    phone.now = FakeBuiltIn.ready;
    phone.answers.add(
      (id) => [
        BuiltInText(id: id, text: 'One '),
        BuiltInText(id: id, text: 'moment'),
        BuiltInAnswered(
          id: id,
          calls: [BuiltInCall(id: '', name: 'notify', argumentsJson: '{}')],
          isCut: false,
          inputTokens: 7,
        ),
      ],
    );
    final events = await model.answer(question).toList();
    expect(
      [for (final event in events.whereType<PhoneModelText>()) event.text],
      ['One ', 'moment'],
    );
    final end = events.last as PhoneModelEnd;
    expect(end.calls.single.name, 'notify');
    expect(end.inputTokens, 7);
    final asked = phone.requests.single;
    expect(asked.system, 'Be kind.');
    expect(asked.turns.map((turn) => turn.role), BuiltInRole.values);
    expect(asked.turns.last.toolName, 'notify');
    expect(asked.tools.single.purpose, 'x');
  });

  test('is not asked while it cannot answer', () async {
    phone.now = now(BuiltInReadiness.off);
    await expectLater(
      model.answer(question),
      fails(LlmFailure.notConfigured, phoneModelOffCode),
    );
    expect(phone.requests, isEmpty);
  });

  test('says why there is no answer', () async {
    phone.now = FakeBuiltIn.ready;
    for (final (failure, expected, code) in [
      (BuiltInFailure.tooLong, LlmFailure.contextOverflow, null),
      (BuiltInFailure.refused, LlmFailure.contentPolicy, null),
      (BuiltInFailure.busy, LlmFailure.overloaded, null),
      (BuiltInFailure.quota, LlmFailure.rateLimit, null),
      (
        BuiltInFailure.background,
        LlmFailure.notConfigured,
        phoneModelBackgroundCode,
      ),
      (
        BuiltInFailure.language,
        LlmFailure.notConfigured,
        phoneModelLanguageCode,
      ),
      (BuiltInFailure.failed, LlmFailure.serverError, null),
    ]) {
      phone.error = BuiltInException(failure, '');
      await expectLater(model.answer(question), fails(expected, code));
    }
    // It was turned off in the meantime.
    phone.error = const BuiltInException(BuiltInFailure.unavailable, '');
    phone.now = now(BuiltInReadiness.off);
    await expectLater(
      model.answer(question),
      fails(LlmFailure.notConfigured, phoneModelOffCode),
    );
  });

  test('stops when nobody listens any more', () async {
    phone.now = FakeBuiltIn.ready;
    await model.answer(question).first;
    expect(phone.cancelled, 1);
  });

  test('is there after the download', () async {
    phone.now = now(BuiltInReadiness.missing);
    await model.review();
    final done = model.install();
    phone.downloading!.add(0.5);
    await pumpEventQueue();
    expect(model.download.value!.done, 0.5);
    phone.now = FakeBuiltIn.ready;
    await phone.downloading!.close();
    await done;
    expect(model.download.value, isNull);
    expect(model.state!.readiness, PhoneModelReadiness.ready);
  });

  test('a download that fails says why', () async {
    Matcher because(TroubleKind kind) =>
        throwsA(isA<Trouble>().having((error) => error.kind, 'kind', kind));
    phone.downloadError = const NativeException(NativeErrorCode.noSpace, '');
    await expectLater(model.install(), because(TroubleKind.storageFull));
    phone.downloadError = const NativeException(NativeErrorCode.failed, '');
    model.isOnline = () => false;
    await expectLater(model.install(), because(TroubleKind.offline));
    expect(model.download.value, isNull);
  });
}
