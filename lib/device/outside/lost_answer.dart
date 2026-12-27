import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:image_picker/image_picker.dart';

/// The user was in a picker or a sheet of the system, and nobody can say any
/// more what they did there.
final class AnswerLost implements Exception {
  const AnswerLost();
}

/// [answer] of something the system shows above the app, or [orElse] when it can
/// never come.
///
/// Android gives the answer to the window that asked. When that window is gone,
/// as after the user swiped the app away, the plugins drop it and their call
/// never completes, while Dart runs on. So it is given up when the app has a new
/// window for [grace].
Future<T> unlessLost<T>(
  Future<T> answer, {
  required FutureOr<T> Function() orElse,
  Duration grace = const Duration(seconds: 5),
}) {
  final result = Completer<T>();
  late final AppLifecycleListener listener;
  Timer? waiting;
  var isWindowGone = false;
  void complete(FutureOr<T> Function() value) {
    if (result.isCompleted) return;
    waiting?.cancel();
    listener.dispose();
    result.complete(Future.sync(value));
  }

  listener = AppLifecycleListener(
    onStateChange: (state) {
      if (state == AppLifecycleState.detached) isWindowGone = true;
      waiting?.cancel();
      if (isWindowGone && state == AppLifecycleState.resumed) {
        waiting = Timer(grace, () => complete(orElse));
      }
    },
  );
  answer.then(
    (value) => complete(() => value),
    onError: (Object error, StackTrace trace) =>
        complete(() => Future.error(error, trace)),
  );
  return result.future;
}

/// What [picker] kept of a call whose answer was lost.
Future<List<XFile>> foundAgain(ImagePicker picker) async {
  final lost = await picker.retrieveLostData();
  if (lost.exception case final error?) throw error;
  return lost.files ?? (throw const AnswerLost());
}
