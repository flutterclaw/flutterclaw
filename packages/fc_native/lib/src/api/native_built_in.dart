import 'dart:async';

import '../built_in.g.dart';
import 'native_exception.dart';
import 'shared_events.dart';

/// The language model that the system brings with it: Apple Intelligence on iOS,
/// Gemini Nano on Android. And open ones, which run inside the app. They work on
/// the phone alone.
abstract interface class NativeBuiltIn {
  /// Asks the system. Call it again when the user comes back to the app: nobody
  /// tells when it changes.
  Future<BuiltInStatus> status();

  /// Pieces of text and one [BuiltInAnswered] at the end, or a
  /// [BuiltInException]. Cancelling the subscription stops the model.
  /// [BuiltInRequest.id] must be a new one.
  Stream<BuiltInEvent> answer(BuiltInRequest request);

  /// Has the system get the model, and ends when it is there. Tells how much of
  /// it is here, from 0 to 1, and null while the whole is not known. Fails with
  /// [NativeErrorCode.noSpace], and with [NativeErrorCode.unsupported] where the
  /// user has to do it. Goes on when nobody listens any more.
  Stream<double?> download();

  Future<OpenModelAbility> openModelAbility();

  /// Frees the memory of the open model that answered last, which otherwise stays
  /// for some minutes, and ends when its files can be deleted.
  Future<void> closeOpenModel();
}

/// Why the model did not answer. [message] is for the log.
final class BuiltInException implements Exception {
  const BuiltInException(this.failure, this.message, {this.retryAfter});

  final BuiltInFailure failure;
  final String message;
  final Duration? retryAfter;

  @override
  String toString() => 'BuiltInException.${failure.name}: $message';
}

final class PlatformBuiltIn implements NativeBuiltIn {
  PlatformBuiltIn([BuiltInHostApi? api]) : _api = api ?? BuiltInHostApi();

  final BuiltInHostApi _api;
  late final _events = SharedEvents(_api.events);

  @override
  Future<BuiltInStatus> status() => calling(
    _api.status,
    absent: () => BuiltInStatus(
      readiness: BuiltInReadiness.none,
      contextWindow: 0,
      takesTools: false,
    ),
  );

  @override
  Stream<BuiltInEvent> answer(BuiltInRequest request) {
    final id = request.id;
    StreamSubscription<BuiltInEvent>? listening;
    late final StreamController<BuiltInEvent> answer;

    Future<void> end([Object? error]) async {
      final events = listening;
      if (events == null) return;
      listening = null;
      if (error != null) answer.addError(error);
      unawaited(answer.close());
      await events.cancel();
    }

    void hear(BuiltInEvent event) {
      switch (event) {
        case BuiltInText() when event.id == id:
          answer.add(event);
        case BuiltInAnswered() when event.id == id:
          answer.add(event);
          unawaited(end());
        case BuiltInFailed() when event.id == id:
          unawaited(
            end(
              BuiltInException(
                event.failure,
                event.message,
                retryAfter: switch (event.retryAfterMs) {
                  final wait? => Duration(milliseconds: wait),
                  null => null,
                },
              ),
            ),
          );
        default:
      }
    }

    answer = StreamController(
      onListen: () async {
        listening = _events.stream.listen(hear, onError: end);
        try {
          await calling(() => _api.answer(request));
        } on NativeException catch (error) {
          await end(error);
        }
      },
      onCancel: () async {
        if (listening == null) return;
        await end();
        await wishing(() => _api.cancel(id));
      },
    );
    return answer.stream;
  }

  @override
  Future<OpenModelAbility> openModelAbility() => calling(
    _api.openModelAbility,
    absent: () => OpenModelAbility(isPossible: false, memoryBytes: 0),
  );

  @override
  Future<void> closeOpenModel() => wishing(_api.closeOpenModel);

  @override
  Stream<double?> download() {
    StreamSubscription<BuiltInEvent>? listening;
    late final StreamController<double?> progress;
    progress = StreamController(
      onListen: () async {
        listening = _events.stream.listen((event) {
          if (event is BuiltInDownloading) progress.add(event.done);
        }, onError: (_) {});
        try {
          await calling(_api.download);
        } on NativeException catch (error) {
          progress.addError(error);
        }
        await listening?.cancel();
        await progress.close();
      },
      onCancel: () => listening?.cancel(),
    );
    return progress.stream;
  }
}
