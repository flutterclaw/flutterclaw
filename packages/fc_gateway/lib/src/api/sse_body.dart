import 'dart:async';
import 'dart:convert';

/// The body of a server-sent event response.
///
/// What a slow reader has not taken is bounded: past the limit the stream is
/// cut off, so that one client cannot fill the memory of the phone.
final class SseBody {
  SseBody({
    required this._heartbeat,
    this.maxBacklogBytes = 4 << 20,
    this.onClosed,
  }) {
    _controller = StreamController<List<int>>(
      onListen: () {
        // What was written before anybody listened is on its way now.
        _backlog = 0;
        if (isOpen) _heartbeat.watch(this);
      },
      onResume: () => _backlog = 0,
      onCancel: _finish,
    );
  }

  final Heartbeat _heartbeat;
  final int maxBacklogBytes;

  /// Called once, when the body ended or the client went away.
  void Function()? onClosed;

  late final StreamController<List<int>> _controller;
  final Completer<void> _closed = Completer();
  int _backlog = 0;
  bool _wrote = false;

  Stream<List<int>> get stream => _controller.stream;

  bool get isOpen => !_closed.isCompleted && !_controller.isClosed;

  /// Completes when nothing more will reach the client.
  Future<void> get closed => _closed.future;

  /// Sends a frame that is already in the format of server-sent events.
  void add(String frame) => addBytes(utf8.encode(frame));

  void addBytes(List<int> bytes) {
    if (!isOpen) return;
    if (_controller.isPaused) {
      _backlog += bytes.length;
      if (_backlog > maxBacklogBytes) {
        abort();
        return;
      }
    }
    _wrote = true;
    _controller.add(bytes);
  }

  /// Ends the response, after [last] when there is one.
  void close([String? last]) {
    if (!isOpen) return;
    if (last != null) add(last);
    if (!isOpen) return;
    unawaited(_controller.close());
    _finish();
  }

  /// Cuts the response off without a goodbye. The client sees that something is
  /// missing.
  void abort() {
    if (!isOpen) return;
    _controller.addError(const SseAborted());
    unawaited(_controller.close());
    _finish();
  }

  void _beat(String frame) {
    if (!_wrote) add(frame);
    _wrote = false;
  }

  void _finish() {
    if (_closed.isCompleted) return;
    _closed.complete();
    _heartbeat.forget(this);
    onClosed?.call();
  }
}

/// The stream was cut off on purpose.
final class SseAborted implements Exception {
  const SseAborted();

  @override
  String toString() => 'The event stream was cut off';
}

/// Keeps quiet streams alive with one timer for all of them, which only exists
/// while there is a stream.
final class Heartbeat {
  Heartbeat({
    this.interval = const Duration(seconds: 10),
    this.frame = ': keepalive\n\n',
  });

  /// A stream that was quiet for this long gets a comment.
  final Duration interval;
  final String frame;
  final Set<SseBody> _bodies = {};
  Timer? _timer;

  bool get isRunning => _timer != null;

  void watch(SseBody body) {
    _bodies.add(body);
    _timer ??= Timer.periodic(interval, (_) {
      for (final body in [..._bodies]) {
        body._beat(frame);
      }
    });
  }

  void forget(SseBody body) {
    _bodies.remove(body);
    if (_bodies.isEmpty) {
      _timer?.cancel();
      _timer = null;
    }
  }
}
