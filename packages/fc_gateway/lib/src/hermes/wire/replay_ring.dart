import 'dart:collection';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';

/// Text that grows: the pieces of one open block, such as an answer being
/// written.
///
/// The ring keeps the pieces of a block in one entry, so a long answer does not
/// push the start of its own turn out of the ring.
final class DeltaBlock {
  const DeltaBlock({
    required this.type,
    required this.fields,
    required this.stamp,
    this.textKey = 'text',
  });

  final String type;

  /// The payload without the text and `offset`, the same for all pieces.
  final JsonMap fields;

  /// Name of the text in the payload.
  final String textKey;

  /// The fields beside the payload, the same for all pieces.
  final JsonMap stamp;

  bool continues(DeltaBlock other) =>
      type == other.type &&
      _same(fields, other.fields) &&
      _same(stamp, other.stamp);

  static bool _same(JsonMap a, JsonMap b) =>
      a.length == b.length &&
      a.entries.every((entry) => b[entry.key] == entry.value);

  /// The parameters of an event that adds [text] to the block at [offset].
  JsonMap event(String text, int? offset) => {
    ...stamp,
    'type': type,
    'payload': {...fields, textKey: text, 'offset': ?offset},
  };
}

/// What a client missed.
typedef MissedEvents = ({List<JsonMap> events, bool hasMore});

/// The latest events of a session, for clients that were away for a moment.
///
/// It is bounded twice, by entries and by size. Sequence numbers never repeat
/// and have no holes, so what fell out is known without keeping a list of it.
final class ReplayRing {
  ReplayRing({this.maxEntries = 512, this.maxBytes = 1 << 20});

  /// About what the bookkeeping of a piece of text costs.
  static const int _pieceCost = 48;

  final int maxEntries;
  final int maxBytes;
  final ListQueue<_Entry> _entries = ListQueue();
  int _bytes = 0;
  int _lastSequence = 0;

  int get bytes => _bytes;
  int get length => _entries.length;
  bool get isEmpty => _entries.isEmpty;
  int get lastSequence => _lastSequence;

  /// Every event up to this one is gone.
  int get droppedThrough =>
      _entries.isEmpty ? _lastSequence : _entries.first.firstSequence - 1;

  /// Stores an event as the JSON text of its parameters. Returns its number.
  int add(String params) {
    final sequence = ++_lastSequence;
    _push(_Record(sequence, params));
    return sequence;
  }

  /// Stores a piece of text, together with the pieces before it when nothing
  /// else came in between. Returns its number.
  int addPiece(DeltaBlock block, String text, {int? offset}) {
    final sequence = ++_lastSequence;
    final last = _entries.isEmpty ? null : _entries.last;
    if (last is _Run && last.block.continues(block)) {
      last.add(sequence, text, offset);
      _bytes += text.length + _pieceCost;
      _trim();
    } else {
      _push(_Run(block)..add(sequence, text, offset));
    }
    return sequence;
  }

  void _push(_Entry entry) {
    _entries.addLast(entry);
    _bytes += entry.size;
    _trim();
  }

  void _trim() {
    while (_entries.length > maxEntries || _bytes > maxBytes) {
      dropOldest();
    }
  }

  /// Makes room, for example when all rings together are too large.
  void dropOldest() => _bytes -= _entries.removeFirst().size;

  /// The events after [sequence], text joined. With [maxBytes] at most about
  /// that much, but always at least one event unless it is 0.
  MissedEvents after(int sequence, {int? maxBytes}) {
    final events = <JsonMap>[];
    var taken = 0;
    for (final entry in _entries) {
      if (entry.lastSequence <= sequence) continue;
      final size = entry.sizeAfter(sequence);
      if (maxBytes != null &&
          (maxBytes <= 0 || (events.isNotEmpty && taken + size > maxBytes))) {
        return (events: events, hasMore: true);
      }
      taken += size;
      events.add(entry.after(sequence));
    }
    return (events: events, hasMore: false);
  }

  /// Size of the events after [sequence].
  int bytesAfter(int sequence) => _entries.fold(
    0,
    (sum, entry) =>
        entry.lastSequence <= sequence ? sum : sum + entry.sizeAfter(sequence),
  );

  /// Whether a transcript lacks something that is in the events after
  /// [sequence]: text of a turn that has not ended.
  bool hasOpenText(int sequence) {
    var isOpen = false;
    for (final entry in _entries) {
      if (entry.lastSequence <= sequence) continue;
      switch (entry) {
        case _Run():
          isOpen = true;
        case _Record():
          if (entry.params.contains('"type":"message.complete"')) {
            isOpen = false;
          }
      }
    }
    return isOpen;
  }
}

sealed class _Entry {
  int get firstSequence;
  int get lastSequence;
  int get size;
  int sizeAfter(int sequence);
  JsonMap after(int sequence);
}

final class _Record extends _Entry {
  _Record(this.sequence, this.params);

  final int sequence;
  final String params;

  @override
  int get firstSequence => sequence;

  @override
  int get lastSequence => sequence;

  @override
  int get size => params.length;

  @override
  int sizeAfter(int sequence) => size;

  @override
  JsonMap after(int sequence) => {
    ...asJsonMap(jsonDecode(params))!,
    'seq': this.sequence,
  };
}

typedef _Piece = ({int sequence, String text, int? offset});

final class _Run extends _Entry {
  _Run(this.block);

  final DeltaBlock block;
  final List<_Piece> _pieces = [];
  int _length = 0;

  void add(int sequence, String text, int? offset) {
    _pieces.add((sequence: sequence, text: text, offset: offset));
    _length += text.length;
  }

  @override
  int get firstSequence => _pieces.first.sequence;

  @override
  int get lastSequence => _pieces.last.sequence;

  @override
  int get size => _length + _pieces.length * ReplayRing._pieceCost;

  Iterable<_Piece> _unseen(int sequence) =>
      _pieces.skipWhile((piece) => piece.sequence <= sequence);

  @override
  int sizeAfter(int sequence) =>
      _unseen(sequence)
          .fold(ReplayRing._pieceCost, (sum, piece) => sum + piece.text.length);

  @override
  JsonMap after(int sequence) {
    final unseen = _unseen(sequence).toList();
    return {
      ...block.event(
        unseen.map((piece) => piece.text).join(),
        unseen.first.offset,
      ),
      'seq': lastSequence,
    };
  }
}
