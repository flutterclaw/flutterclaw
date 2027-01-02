import 'dart:async';

import 'package:fc_core/fc_core.dart';

import '../api/prompt.dart';
import 'turn.dart';
import 'turn_stop.dart';

/// A session that has a slot: its turn runs or is about to start.
final class TurnSlot {
  TurnSlot(this.sessionId, {required this.isSubagent});

  final String sessionId;
  final bool isSubagent;
  final CancelToken cancel = CancelToken();
  StopReason? stopReason;

  /// Stop was pressed before the turn began, with prompts waiting behind it.
  bool holdsQueue = false;

  /// Null until the prompt is claimed.
  Turn? turn;

  /// The turn waits for something outside of the phone, so others may run
  /// instead of it.
  bool isAway = false;

  /// Completes when a turn that was away has its place again.
  Completer<void>? returning;

  /// Completes when the slot is free again.
  late final Future<void> done;

  void stop(StopReason reason) {
    stopReason ??= reason;
    turn?.stopReason ??= reason;
    cancel.cancel(describeStop(reason));
  }
}
