import 'dart:async';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';

import '../model/content.dart';
import '../model/error.dart';
import '../model/live.dart';
import '../model/request.dart';
import '../model/usage.dart';

/// The calls of a fake whose test is about something else.
base mixin WithoutLive implements LiveClient {
  @override
  List<LiveModel> liveModels(String providerId) => const [];

  @override
  LiveModel? liveModel(ModelRef ref) => null;

  @override
  Future<LiveSession> openLive(LiveRequest request) =>
      throw const LlmException(LlmFailure.notConfigured, 'No calls here');
}

/// Calls that a test holds from the other end.
base mixin ScriptedLive implements LiveClient {
  /// Models for calls that providers are said to have.
  List<LiveModel> live = [];

  /// What the next call fails with.
  LlmException? liveError;

  /// The calls so far.
  final List<FakeLiveSession> voiceCalls = [];

  @override
  List<LiveModel> liveModels(String providerId) => [
    for (final model in live)
      if (model.ref.provider == providerId) model,
  ];

  @override
  LiveModel? liveModel(ModelRef ref) =>
      live.where((model) => model.ref == ref).firstOrNull;

  @override
  Future<LiveSession> openLive(LiveRequest request) async {
    if (liveError case final error?) {
      liveError = null;
      throw error;
    }
    final call = FakeLiveSession(request);
    voiceCalls.add(call);
    return call;
  }
}

/// A call whose model says what the test wants.
final class FakeLiveSession implements LiveSession {
  FakeLiveSession(this.request) {
    request.cancel.onCancel((_) => unawaited(close()));
  }

  final LiveRequest request;
  final StreamController<LiveEvent> _events = StreamController();

  /// What the session was given.
  final BytesBuilder sound = BytesBuilder();
  final List<({String text, bool wantsAnswer})> told = [];
  final List<List<ToolResultPart>> answers = [];
  int pauses = 0;
  bool isClosed = false;

  void emit(LiveEvent event) => _events.add(event);

  /// Somebody says [text].
  void hears(String text) => emit(LiveHeard(text));

  /// The model says [text], with a little sound.
  void says(String text) {
    emit(LiveSound(Uint8List(480)));
    emit(LiveSaid(text));
  }

  void isDone({LlmUsage usage = const LlmUsage(input: 10, output: 5)}) =>
      emit(LiveAnswered(usage: usage));

  void calls(String name, JsonMap arguments, {String id = 'live_1'}) => emit(
    LiveCalls([
      ToolCallPart(id: id, name: name, argumentsJson: canonicalJson(arguments)),
    ]),
  );

  void fail(LlmException error) {
    _events.addError(error);
    unawaited(close());
  }

  @override
  ModelRef get model => request.models.first;

  @override
  Stream<LiveEvent> get events => _events.stream;

  @override
  void hear(Uint8List pcm) => sound.add(pcm);

  @override
  void stopHearing() => pauses++;

  @override
  void tell(String text, {bool wantsAnswer = true}) =>
      told.add((text: text, wantsAnswer: wantsAnswer));

  @override
  void answer(List<ToolResultPart> results) => answers.add(results);

  @override
  Future<void> close() async {
    if (isClosed) return;
    isClosed = true;
    // It waits for a listener, and there may be none.
    unawaited(_events.close());
  }
}
