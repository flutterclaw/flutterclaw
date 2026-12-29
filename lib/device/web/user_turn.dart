import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:flutter/foundation.dart';

import 'shown_page.dart';
import 'web_engine.dart';

const Duration _slide = Duration(seconds: 1);

/// Hands [page] to the user and completes when the agent can touch it again.
Future<bool> showToUser(
  EnginePage page,
  ShowPage show, {
  required ValueListenable<Uri?> address,
  required String askedBy,
  required String reason,
  required Future<void> ended,
  CancelToken? cancel,
}) async {
  final gone = Completer<void>();
  final end = CancelToken();
  final stopWithAgent = cancel?.onCancel(end.cancel);
  unawaited(ended.then((_) => end.cancel()));
  try {
    final isDone = await show(
      ShownPage(
        address: address,
        askedBy: askedBy,
        reason: reason,
        view: () => page.view(onGone: gone.complete),
      ),
      end,
    );
    // The sheet slides away with the page in it. Until it is gone the agent
    // could not touch the page. If it was never built, nothing goes.
    await Future.any([gone.future, Future<void>.delayed(_slide)]);
    cancel?.throwIfCancelled();
    return isDone;
  } finally {
    stopWithAgent?.call();
  }
}
