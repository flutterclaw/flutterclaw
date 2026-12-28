import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../api/chat_handle.dart';
import '../api/timeline.dart';
import '../api/trouble.dart';
import '../ports/outbox.dart';

/// A message that no turn has begun with, with what is known of its way to the
/// agent.
final class WaitingMessage {
  WaitingMessage({
    required this.id,
    required this.text,
    this.at,
    this.message,
    this.rowBefore,
    this.turn,
  });

  /// A note that was remembered with [noteToJson].
  WaitingMessage.note(JsonMap json)
    : id = json.str('id') ?? '',
      text = json.str('text') ?? '',
      at = DateTime.tryParse(json.str('at') ?? ''),
      message = ChatMessage(text: json.str('text') ?? ''),
      isSteering = true,
      turn = json.str('turn'),
      rowBefore = json.integer('row'),
      callsBefore = json.integer('calls'),
      acceptedAt = -1;

  static const Trouble _lost = Trouble(
    TroubleKind.broken,
    detail: 'The turn ended before the agent read this message',
  );

  final String id;
  final String text;
  final DateTime? at;

  /// Null when it was not written here.
  final ChatMessage? message;

  /// The last row that was known when it was written.
  final int? rowBefore;

  /// While the outbox has it.
  Outgoing? outgoing;

  /// While the line of the machine has it.
  HermesAdmission? admission;
  bool isHeld = false;

  /// It starts as soon as the machine gets to it.
  bool isNext = false;

  /// It is being given to the turn that runs.
  bool isNote = false;

  /// The machine has it or not. It does not know a message again, and has not
  /// answered yet.
  bool isUnclear = false;

  /// A turn that runs has it, and the agent has not read it yet.
  bool isSteering = false;

  /// The admission of that turn. Null if it is not known.
  String? turn;

  /// How many calls of the turn were over when the machine took this note. The
  /// agent reads it when more are. Null if nobody counted.
  int? callsBefore;

  /// Some of what the turn did before that is not shown yet, so nobody can count
  /// now.
  bool isEarly = false;

  /// The turn is over, but nobody has seen this note in it.
  bool isLost = false;
  bool isGone = false;

  /// When the machine took it.
  int? acceptedAt;

  /// A row or a turn can be about it that does not say so.
  bool get canHaveOtherName => outgoing == null || isNote || isUnclear;

  /// Whether [turn] has read it when [calls] of its calls are over.
  bool isReadAfter(int calls, {String? turn}) => switch (callsBefore) {
    final before? =>
      isSteering && !isEarly && !isLost && isFor(turn) && before < calls,
    null => false,
  };

  /// Whether it can have been given to [turn].
  bool isFor(String? turn) =>
      turn == null || this.turn == null || this.turn == turn;

  /// The agent had not read it when [calls] calls were over.
  void waitsFor(int calls) => callsBefore = max(callsBefore ?? 0, calls);

  SendState get state {
    if (outgoing case final outgoing?) return outgoing.state;
    if (isLost) return const NotSent(_lost);
    final admission = this.admission;
    if (admission == null) return const Sent();
    if (admission.status == AdmissionStatus.unknown) return const Uncertain();
    return isNext ? const Sent() : Queued(isHeld: isHeld);
  }

  JsonMap noteToJson() => {
    'id': id,
    'text': text,
    'at': ?at?.toIso8601String(),
    'turn': ?turn,
    'row': ?rowBefore,
    'calls': ?callsBefore,
  };
}
