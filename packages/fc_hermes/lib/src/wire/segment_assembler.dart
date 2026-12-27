import 'events/event.dart';

/// New text of a streamed answer.
final class SegmentText {
  const SegmentText({
    required this.segment,
    required this.text,
    this.startsSegment = false,
    this.isIncomplete = false,
  });

  final int segment;

  /// Only what was not there before; empty if the delta repeated known text.
  final String text;

  /// This is the first text after a tool call.
  final bool startsSegment;

  /// Something before this text is missing. The complete answer that ends the
  /// turn fills the hole.
  final bool isIncomplete;
}

/// Puts the deltas of one turn in place.
///
/// A replay can overlap with what was already shown, and it joins small deltas
/// into larger ones that start in the middle of known text. The offsets, in
/// UTF-16 units like Dart string indexes, say exactly what is new.
final class SegmentAssembler {
  int _segment = 0;
  int _length = 0;
  bool _boundary = false;

  int get segment => _segment;

  /// UTF-16 length of the current segment so far.
  int get length => _length;

  /// Returns the new text of [delta], or null if it has none.
  SegmentText? add(MessageDeltaEvent delta) {
    final text = delta.text;
    if (text == null) {
      _boundary = true;
      return null;
    }
    final target = delta.segment ?? (_boundary ? _segment + 1 : _segment);
    if (target < _segment) return null;
    final starts = target > _segment || (_boundary && _length > 0);
    if (target > _segment) {
      _segment = target;
      _length = 0;
    }
    _boundary = false;
    final offset = delta.offset ?? _length;
    if (offset + text.length <= _length) return null;
    final fresh = offset < _length ? text.substring(_length - offset) : text;
    final hole = offset > _length;
    _length = offset + text.length;
    if (fresh.isEmpty) return null;
    return SegmentText(
      segment: _segment,
      text: fresh,
      startsSegment: starts,
      isIncomplete: hole,
    );
  }

  /// Starts over, for the next turn.
  void reset() {
    _segment = 0;
    _length = 0;
    _boundary = false;
  }
}
