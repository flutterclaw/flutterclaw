import 'dart:async';

import 'package:fc_native/fc_native.dart';
import 'package:fc_native/src/built_in.g.dart' show BuiltInHostApi;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The native half, played by a test.
final class _Phone implements BuiltInHostApi {
  final StreamController<BuiltInEvent> said = StreamController.broadcast();
  final List<String> asked = [];
  final List<String> cancelled = [];
  PlatformException? refusal;

  @override
  Stream<BuiltInEvent> events() => said.stream;

  @override
  Future<void> answer(BuiltInRequest request) async {
    if (refusal case final refusal?) throw refusal;
    asked.add(request.id);
  }

  @override
  Future<void> cancel(String id) async => cancelled.add(id);

  @override
  Future<void> download() async {
    said
      ..add(BuiltInDownloading())
      ..add(BuiltInDownloading(done: 0.5));
    await pumpEventQueue();
    if (refusal case final refusal?) throw refusal;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Phone phone;
  late NativeBuiltIn model;

  setUp(() {
    phone = _Phone();
    model = PlatformBuiltIn(phone);
  });

  BuiltInRequest request(String id) =>
      BuiltInRequest(id: id, system: '', turns: const [], tools: const []);

  test('each question hears its own answer', () async {
    final first = model.answer(request('a')).toList();
    final second = model.answer(request('b')).toList();
    await pumpEventQueue();
    expect(phone.asked, ['a', 'b']);
    phone.said
      ..add(BuiltInText(id: 'b', text: 'two'))
      ..add(BuiltInText(id: 'a', text: 'one'))
      ..add(BuiltInAnswered(id: 'a', calls: const [], isCut: false))
      ..add(BuiltInAnswered(id: 'b', calls: const [], isCut: true));
    expect((await first).first, isA<BuiltInText>());
    expect(((await first).first as BuiltInText).text, 'one');
    expect(((await second).last as BuiltInAnswered).isCut, isTrue);
    expect(phone.cancelled, isEmpty);
    expect(phone.said.hasListener, isFalse);
  });

  test('a failure ends the answer with its reason', () async {
    final answer = expectLater(
      model.answer(request('a')),
      emitsInOrder([
        emitsError(
          isA<BuiltInException>()
              .having((e) => e.failure, 'failure', BuiltInFailure.quota)
              .having((e) => e.retryAfter, 'wait', const Duration(seconds: 2)),
        ),
        emitsDone,
      ]),
    );
    await pumpEventQueue();
    phone.said.add(
      BuiltInFailed(
        id: 'a',
        failure: BuiltInFailure.quota,
        message: '',
        retryAfterMs: 2000,
      ),
    );
    await answer;
  });

  test('whoever stops listening stops the model', () async {
    final listening = model.answer(request('a')).listen(null);
    await pumpEventQueue();
    await listening.cancel();
    expect(phone.cancelled, ['a']);
    expect(phone.said.hasListener, isFalse);
  });

  test('a phone that refuses says so', () async {
    phone.refusal = PlatformException(code: 'unsupported');
    await expectLater(
      model.answer(request('a')),
      emitsInOrder([emitsError(isA<NativeException>()), emitsDone]),
    );
  });

  test('a download tells how far it is, and how it ends', () async {
    expect(await model.download().toList(), [null, 0.5]);
    phone.refusal = PlatformException(code: 'noSpace');
    await expectLater(
      model.download(),
      emitsThrough(
        emitsError(
          isA<NativeException>().having(
            (error) => error.code,
            'code',
            NativeErrorCode.noSpace,
          ),
        ),
      ),
    );
  });
}
