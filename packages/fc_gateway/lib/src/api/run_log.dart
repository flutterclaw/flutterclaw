import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import 'sse_body.dart';

/// The events of one run, numbered from zero and kept so that a client that
/// lost its connection can go on where it was.
///
/// Each event is encoded once, whoever reads it and however often.
final class RunLog {
  RunLog(this.runId, {int maxEvents = 1000, int maxBytes = 1 << 20})
    : _kept = RingBuffer(
        maxEntries: maxEvents,
        maxBytes: maxBytes,
        sizeOf: (entry) => entry.bytes.length,
      );

  final String runId;
  final RingBuffer<({int seq, List<int> bytes})> _kept;
  final Set<SseBody> _readers = {};
  int _next = 0;
  bool _isOver = false;

  static const String _open = ': open\n\n';
  static const String _closed = ': stream closed\n\n';

  bool get isOver => _isOver;

  /// Appends [event], which has no `seq` yet.
  void add(JsonMap event) {
    if (_isOver) return;
    final seq = _next++;
    final bytes = utf8.encode(
      encodeSse(jsonEncode({...event, 'seq': seq}), id: '$seq'),
    );
    _kept.add((seq: seq, bytes: bytes));
    for (final reader in [..._readers]) {
      reader.addBytes(bytes);
    }
  }

  /// Nothing more will happen; the readers are told and let go.
  void finish() {
    if (_isOver) return;
    _isOver = true;
    for (final reader in [..._readers]) {
      reader.close(_closed);
    }
    _readers.clear();
  }

  /// Sends what happened after [after] to [reader], and then what happens.
  /// Without [after], everything that is kept.
  void attach(SseBody reader, {int? after, required double timestamp}) {
    reader.add(_open);
    final wanted = (after ?? -1) + 1;
    final oldest = _kept.isEmpty ? _next : _kept.first.seq;
    if (wanted < oldest) {
      reader.add(
        encodeSse(
          jsonEncode({
            'event': 'replay.truncated',
            'run_id': runId,
            'timestamp': timestamp,
            'oldest_retained_seq': oldest,
            'requested_seq': wanted,
          }),
        ),
      );
    }
    for (final entry in _kept.values) {
      if (entry.seq >= wanted) reader.addBytes(entry.bytes);
    }
    if (_isOver) {
      reader.close(_closed);
      return;
    }
    _readers.add(reader);
    reader.closed.then((_) => _readers.remove(reader));
  }
}
