import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../api/chat.dart';
import '../api/chat_handle.dart';
import '../api/files.dart';
import '../ports/outbox.dart';
import 'line.dart';
import 'session_leases.dart';

/// Knows what resting would interrupt: messages being handed over, and the
/// turns they start.
///
/// A turn that was started here keeps its chat followed until it ends, also
/// when the chat is closed, so that the agent can still ask for approval. A
/// connection that breaks does not end it: the next one says how it stands.
final class AwaitedTurns {
  AwaitedTurns(
    this._line, {
    required this._onChanged,
    this._clock = const SystemClock(),
  }) {
    _frames = _line.connection.frames.listen(_receive);
  }

  /// How long a turn is worth being connected for while there is no connection.
  static const Duration patience = Duration(minutes: 5);

  final HermesLine _line;
  final Clock _clock;
  final void Function() _onChanged;

  late final StreamSubscription<HermesFrame> _frames;
  final Map<String, SessionLease> _turns = {};
  int _sending = 0;

  /// On the monotonic clock. Null while there is a connection.
  Duration? _lostAt;

  bool get isBusy {
    if (_sending > 0) return true;
    final lostAt = _lostAt;
    return _turns.isNotEmpty &&
        (lostAt == null || _clock.elapsed() - lostAt < patience);
  }

  /// [sender], counted while it works.
  ChatSender track(ChatSender sender) => _TrackedSender(sender, this);

  Future<T> _count<T>(Future<T> Function() work) async {
    _sending++;
    _onChanged();
    try {
      return await work();
    } finally {
      _sending--;
      _onChanged();
    }
  }

  /// Waits for the turn that a message to [chat] has started.
  void _await(ChatRef chat) => _follow(chat.chatId, chat.agentId);

  void _follow(String id, String? profile) {
    if (_turns.containsKey(id)) return;
    final lease = _turns[id] = _line.leases.hold(id, profile: profile);
    _onChanged();
    unawaited(
      lease.snapshot.then((snapshot) {
        // It can be over before the chat was followed.
        if (!snapshot.isRunning) _end(id);
      }, onError: (Object _) => _end(id)),
    );
  }

  void _receive(HermesFrame frame) {
    if (_turns.isEmpty) return;
    final isOver = switch (frame.event) {
      MessageCompleteEvent() ||
      TurnErrorEvent() ||
      SessionUnavailableEvent() => true,
      SessionInfoEvent(:final info) => info.isRunning == false,
      SessionSnapshotEvent(:final snapshot) => !snapshot.isRunning,
      _ => false,
    };
    if (!isOver) return;
    // What somebody waits for comes in another chat.
    if (frame.event case MessageCompleteEvent(:final continuedSessionId?)
        when _turns.containsKey(frame.sessionId)) {
      _follow(continuedSessionId, _turns[frame.sessionId]!.profile);
    }
    _end(frame.sessionId);
  }

  void _end(String sessionId) {
    final lease = _turns.remove(sessionId);
    if (lease == null) return;
    lease.release();
    _onChanged();
  }

  void connected() => _lostAt = null;

  void connectionLost() => _lostAt ??= _clock.elapsed();

  /// Stops waiting, because nobody wants a connection any more.
  void giveUp() {
    if (_turns.isEmpty) return;
    for (final lease in _turns.values) {
      lease.release();
    }
    _turns.clear();
    _onChanged();
  }

  Future<void> close() async {
    await _frames.cancel();
    _turns.clear();
  }
}

final class _TrackedSender implements ChatSender {
  _TrackedSender(this._inner, this._turns);

  final ChatSender _inner;
  final AwaitedTurns _turns;

  @override
  Future<String> createChat({
    required String agentId,
    required String requestId,
    CancelToken? cancel,
  }) => _turns._count(
    () => _inner.createChat(
      agentId: agentId,
      requestId: requestId,
      cancel: cancel,
    ),
  );

  @override
  Future<JsonMap> upload(
    ChatRef chat,
    ChatFile file, {
    void Function(double progress)? onProgress,
    CancelToken? cancel,
  }) => _turns._count(
    () => _inner.upload(chat, file, onProgress: onProgress, cancel: cancel),
  );

  @override
  Future<void> submit(
    ChatRef chat, {
    required String id,
    required String text,
    required List<JsonMap> files,
    required SendMode mode,
    bool isShared = false,
    String? agreedTo,
    CancelToken? cancel,
  }) => _turns._count(() async {
    await _inner.submit(
      chat,
      id: id,
      text: text,
      files: files,
      mode: mode,
      isShared: isShared,
      agreedTo: agreedTo,
      cancel: cancel,
    );
    _turns._await(chat);
  });
}
