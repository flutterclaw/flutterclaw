import 'frame.dart';

/// What to do with a frame.
enum FrameVerdict {
  accept,

  /// Already applied, before or during a replay.
  duplicate,

  /// Belongs to a turn that a newer one has replaced.
  superseded,

  /// The server numbers this session anew: earlier events may be lost.
  newEpoch,
}

/// How far the event stream of one session has been applied.
final class SessionCursor {
  SessionCursor({this.sequence = 0, this.epoch, this.generation});

  /// The last applied sequence number; 0 before the first event.
  int sequence;

  /// The numbering [sequence] belongs to; null until the server names one.
  String? epoch;

  /// The highest turn seen.
  int? generation;
  int? _authorityEpoch;

  /// Judges [frame] and, unless it is a duplicate or starts a new epoch, moves
  /// the cursor past it.
  FrameVerdict admit(HermesFrame frame) {
    final frameEpoch = frame.replayEpoch;
    if (frameEpoch != null && epoch != null && frameEpoch != epoch) {
      return FrameVerdict.newEpoch;
    }
    final next = frame.sequence;
    if (next != null) {
      if (next <= sequence) return FrameVerdict.duplicate;
      sequence = next;
      epoch ??= frameEpoch;
    }
    return _isSuperseded(frame) ? FrameVerdict.superseded : FrameVerdict.accept;
  }

  /// Continues from a snapshot, which contains everything up to its own
  /// position.
  void moveTo({int? sequence, String? epoch, int? generation}) {
    final sameNumbering =
        epoch == null || this.epoch == null || epoch == this.epoch;
    if (sequence != null && (!sameNumbering || sequence > this.sequence)) {
      this.sequence = sequence;
    }
    if (epoch != null) this.epoch = epoch;
    if (generation != null && generation > (this.generation ?? -1)) {
      this.generation = generation;
    }
  }

  /// Forgets the numbering, so that the next frame or snapshot defines it.
  void restart({String? epoch}) {
    sequence = 0;
    this.epoch = epoch;
  }

  /// Only the content of a turn is dropped. Late notices such as a settled
  /// approval stay useful after the next turn has begun.
  bool _isSuperseded(HermesFrame frame) {
    final authority = frame.authorityEpoch;
    if (authority != null) {
      if (authority > (_authorityEpoch ?? authority)) generation = null;
      _authorityEpoch = authority;
    }
    final turn = frame.executionGeneration;
    if (turn == null) return false;
    final highest = generation;
    if (highest == null || turn >= highest) {
      generation = turn;
      return false;
    }
    return _isTurnContent(frame.type);
  }

  static bool _isTurnContent(String type) =>
      type == 'message.delta' ||
      type == 'message.interim' ||
      type == 'message.start' ||
      type.startsWith('reasoning.') ||
      type.startsWith('thinking.') ||
      type.startsWith('tool.') ||
      type == 'status.update' ||
      type == 'agent.step';
}
