import 'dart:async';

import '../phone/phone_model.dart';

/// A model of the phone that says what a test wants.
final class FakePhoneModel implements PhoneModel {
  FakePhoneModel({this.state = built});

  /// Like the one of a recent phone.
  static const PhoneModelState built = PhoneModelState(
    id: 'gemini-nano',
    name: 'Gemini Nano',
    readiness: PhoneModelReadiness.ready,
    contextWindow: 4000,
  );

  @override
  PhoneModelState? state;

  @override
  List<PhoneModelState> downloadable = const [];

  /// What it was asked, in order.
  final List<PhoneModelRequest> requests = [];

  /// Its answers, in order; the last one is repeated.
  List<List<PhoneModelEvent>> answers = const [
    [PhoneModelText('Hello.'), PhoneModelEnd(inputTokens: 20, outputTokens: 3)],
  ];

  /// Thrown after the text of the next answer.
  Exception? failure;

  /// Whether it goes on until somebody stops it.
  bool isEndless = false;

  /// How many answers were given up.
  int stopped = 0;

  @override
  Stream<PhoneModelEvent> answer(PhoneModelRequest request) {
    final model = request.model;
    if (phoneModelTrouble(stateOf(model), provider: model.provider)
        case final trouble?) {
      return Stream.error(trouble);
    }
    requests.add(request);
    final index = requests.length - 1;
    final events = answers[index < answers.length ? index : answers.length - 1];
    var isOver = false;
    late final StreamController<PhoneModelEvent> controller;
    controller = StreamController(
      onListen: () {
        events.whereType<PhoneModelText>().forEach(controller.add);
        if (isEndless) return;
        isOver = true;
        if (failure case final failure?) {
          controller.addError(failure);
          this.failure = null;
        } else {
          events.whereType<PhoneModelEnd>().forEach(controller.add);
        }
        unawaited(controller.close());
      },
      onCancel: () {
        if (!isOver) stopped++;
      },
    );
    return controller.stream;
  }
}
