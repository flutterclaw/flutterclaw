import 'dart:async';

import '../api/native_built_in.dart';
import '../api/native_exception.dart';
import '../built_in.g.dart';

/// A model of the system that says what a test wants. The phone has none until a
/// test sets [now].
final class FakeBuiltIn implements NativeBuiltIn {
  BuiltInStatus now = BuiltInStatus(
    readiness: BuiltInReadiness.none,
    contextWindow: 0,
    takesTools: false,
  );

  /// A model that can answer.
  static BuiltInStatus get ready => BuiltInStatus(
    readiness: BuiltInReadiness.ready,
    contextWindow: 4000,
    takesTools: true,
  );

  /// What the next questions are answered with, each with its own id.
  final List<List<BuiltInEvent> Function(String id)> answers = [];

  /// What a question fails with.
  Exception? error;

  final List<BuiltInRequest> requests = [];
  int asked = 0;

  /// Questions that nobody wanted the answer to any more.
  int cancelled = 0;

  /// The download that runs. A test tells its progress and closes it.
  StreamController<double?>? downloading;
  NativeException? downloadError;

  OpenModelAbility ability = OpenModelAbility(
    isPossible: false,
    memoryBytes: 0,
  );

  /// How often the memory of an open model was freed.
  int closed = 0;

  @override
  Future<OpenModelAbility> openModelAbility() async => ability;

  @override
  Future<void> closeOpenModel() async => closed++;

  @override
  Future<BuiltInStatus> status() async {
    asked++;
    return now;
  }

  @override
  Stream<BuiltInEvent> answer(BuiltInRequest request) async* {
    requests.add(request);
    if (error case final error?) throw error;
    var isComplete = false;
    try {
      if (answers.isEmpty) {
        yield BuiltInText(id: request.id, text: 'ok');
        yield BuiltInAnswered(id: request.id, calls: const [], isCut: false);
      } else {
        yield* Stream.fromIterable(answers.removeAt(0)(request.id));
      }
      isComplete = true;
    } finally {
      if (!isComplete) cancelled++;
    }
  }

  @override
  Stream<double?> download() {
    if (downloadError case final error?) return Stream.error(error);
    return (downloading = StreamController()).stream;
  }
}
