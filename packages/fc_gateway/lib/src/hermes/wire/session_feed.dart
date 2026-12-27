import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import 'replay_ring.dart';
import 'wire_frame.dart';

/// Gets the events of a session as they happen.
abstract interface class FeedListener {
  void deliver(WireFrame frame);
}

/// The events of one session: numbers them, sends them to everybody who watches
/// the session and keeps the latest ones for those who come back.
final class SessionFeed {
  SessionFeed({
    required this.sessionId,
    required this.epoch,
    required this._veil,
    this._window = usualWindow,
    ReplayRing? ring,
  }) : _ring = ring ?? ReplayRing();

  /// Clients that ask for a page and missed more than this load the transcript
  /// instead, which is shorter: it holds previews of tool results.
  static const int reloadBytes = 256 << 10;

  final String sessionId;

  /// Names the numbering. It is new whenever the feed is, so a client notices
  /// that its position means nothing any more.
  final String epoch;

  static Duration usualWindow() => const Duration(milliseconds: 60);

  /// How long text is collected before it is sent. A feed outlives many turns,
  /// so it asks each time.
  final Duration Function() _window;
  final String Function(String json) _veil;
  final ReplayRing _ring;
  final Set<FeedListener> _listeners = {};

  Timer? _timer;
  DeltaBlock? _block;
  final StringBuffer _text = StringBuffer();
  int? _offset;

  int get lastSequence => _ring.lastSequence;
  int get bytes => _ring.bytes;
  bool get isWatched => _listeners.isNotEmpty;
  Iterable<FeedListener> get listeners => _listeners;

  /// Frees the oldest event. Returns false when there is none.
  bool dropOldest() {
    if (_ring.isEmpty) return false;
    _ring.dropOldest();
    return true;
  }

  /// Starts sending to [listener]. Text that waits goes out first, so the
  /// newcomer starts at [lastSequence] exactly.
  void watch(FeedListener listener) {
    flush();
    _listeners.add(listener);
  }

  void unwatch(FeedListener listener) {
    if (_listeners.remove(listener) && _listeners.isEmpty) flush();
  }

  /// Sends an event. [stamp] holds the fields next to the payload that say
  /// which turn it belongs to.
  void publish(String type, JsonMap payload, {JsonMap stamp = const {}}) {
    flush();
    final params = _veil(
      jsonEncode({
        ...stamp,
        'type': type,
        'session_id': sessionId,
        'payload': payload,
        'replay_epoch': epoch,
      }),
    );
    _send(params, _ring.add(params));
  }

  /// Adds text to a block. The first piece goes out at once, the ones after it
  /// joined, several times a second. Without a listener nothing waits and no
  /// timer runs.
  void publishText(DeltaBlock block, String text, {int? offset}) {
    if (_block case final open? when !open.continues(block)) flush();
    if (_timer == null) {
      _sendText(block, text, offset);
      if (_listeners.isNotEmpty) _timer = Timer(_window(), _tick);
      _block = block;
      return;
    }
    if (_text.isEmpty) _offset = offset;
    _block = block;
    _text.write(text);
  }

  void _tick() {
    _timer = null;
    if (_text.isEmpty) {
      _block = null;
      return;
    }
    _sendWaiting();
    _timer = Timer(_window(), _tick);
  }

  /// Sends the text that waits. Everything that must come after it calls this
  /// first.
  void flush() {
    _timer?.cancel();
    _timer = null;
    if (_text.isNotEmpty) _sendWaiting();
    _block = null;
  }

  void _sendWaiting() {
    final text = _text.toString();
    _text.clear();
    _sendText(_block!, text, _offset);
  }

  void _sendText(DeltaBlock block, String text, int? offset) {
    // The offsets that follow count the text as it is, so it is not veiled.
    final sequence = _ring.addPiece(block, text, offset: offset);
    if (_listeners.isEmpty) return;
    _send(
      jsonEncode({
        ...block.event(text, offset),
        'session_id': sessionId,
        'replay_epoch': epoch,
      }),
      sequence,
    );
  }

  void _send(String params, int sequence) {
    if (_listeners.isEmpty) return;
    final frame = WireFrame.event(params, sequence: sequence);
    for (final listener in _listeners.toList()) {
      listener.deliver(frame);
    }
  }

  /// The answer to `session.events.since` for a client that has seen
  /// everything up to [sequence] of the numbering [seenEpoch], without the open
  /// requests. [maxBytes] asks for a page.
  JsonMap since(int sequence, {String? seenEpoch, int? maxBytes}) {
    flush();
    final latest = lastSequence;
    final isLost =
        seenEpoch != epoch ||
        sequence > latest ||
        sequence < _ring.droppedThrough ||
        (maxBytes != null &&
            _ring.bytesAfter(sequence) > reloadBytes &&
            !_ring.hasOpenText(sequence));
    final missed = isLost
        ? (events: const <JsonMap>[], hasMore: false)
        : _ring.after(sequence, maxBytes: maxBytes);
    return {
      'events': [
        for (final event in missed.events)
          {...event, 'session_id': sessionId, 'replay_epoch': epoch},
      ],
      'latest_seq': latest,
      'last_sequence': latest,
      'epoch': epoch,
      'replay_epoch': epoch,
      'truncated': isLost,
      'snapshot_required': isLost,
      'count': missed.events.length,
      if (maxBytes != null) 'more': missed.hasMore,
    };
  }

  void close() {
    _timer?.cancel();
    _timer = null;
    _listeners.clear();
  }
}
