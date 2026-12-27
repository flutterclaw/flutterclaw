import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import '../kernel/kernel.dart';

/// Runs a model call beside the conversation, such as a title, and returns its
/// answer.
///
/// Throws an [LlmException] when it fails, or takes longer than [total], or
/// produces nothing for [silence]. Throws a [CancelledException] when [cancel]
/// fires.
Future<LlmCompleted> sideCall(
  Kernel kernel,
  LlmRequest Function(CancelToken token) request, {
  required CancelToken cancel,
  required Duration total,
  Duration? silence,
}) async {
  final token = cancel.child();
  var isLate = false;
  void expire() {
    isLate = true;
    token.cancel('timeout');
  }

  final limit = Timer(total, expire);
  Timer? quiet;
  void stir() {
    if (silence == null) return;
    quiet?.cancel();
    quiet = Timer(silence, expire);
  }

  StreamSubscription<LlmEvent>? events;
  try {
    token.throwIfCancelled();
    stir();
    final done = Completer<LlmCompleted>();
    events = kernel.llm
        .generate(request(token))
        .listen(
          (event) {
            stir();
            if (event is LlmCompleted && !done.isCompleted) {
              done.complete(event);
            }
          },
          onError: (Object error, StackTrace stack) {
            if (!done.isCompleted) done.completeError(error, stack);
          },
          onDone: () {
            if (done.isCompleted) return;
            done.completeError(
              const LlmException(
                LlmFailure.incompleteResponse,
                'The answer ended before it was complete.',
              ),
            );
          },
          cancelOnError: true,
        );
    return await token.race(done.future);
  } on CancelledException {
    if (!isLate || cancel.isCancelled) rethrow;
    throw const LlmException(LlmFailure.timeout, 'The model took too long.');
  } finally {
    limit.cancel();
    quiet?.cancel();
    events?.cancel().ignore();
    token.dispose();
  }
}

/// The model for small jobs, if the user chose one, then [models].
List<ModelRef> sideModels(Kernel kernel, List<ModelRef> models) => {
  ?ModelRef.tryParse(kernel.setting<String>('auxiliary.model', '')),
  ...models,
}.toList();
