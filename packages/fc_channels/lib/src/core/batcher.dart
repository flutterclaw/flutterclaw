import 'dart:async';

import 'package:fc_core/fc_core.dart';

import '../adapter/channel_event.dart';

/// Names a conversation of one channel: the chat and its thread.
typedef ChatKey = (String chatId, String? threadId);

ChatKey keyOf(ChatRef chat) => (chat.id, chat.threadId);

/// Puts messages together that belong together: apps split a long text into
/// several messages, and an album arrives one photo at a time.
///
/// There is one timer per chat, and only while a message waits.
final class Batcher {
  Batcher({
    required this._onBatch,
    required this._quiet,
    this._longest = const Duration(seconds: 3),
    this._clock = const SystemClock(),
  });

  /// More than any album or pasted text has.
  static const int _maxMessages = 30;

  final Future<void> Function(List<MessageReceived> messages) _onBatch;

  /// A batch is over when nothing arrived for this long.
  final Duration _quiet;

  /// Somebody who writes without a pause is answered after this time.
  final Duration _longest;
  final Clock _clock;
  final Map<ChatKey, _Batch> _open = {};

  /// Completes when the batch that holds [message] was taken care of, with the
  /// error of the callback if it failed.
  Future<void> add(MessageReceived message) {
    final key = keyOf(message.chat);
    if (_open[key] case final batch?
        when batch.messages.first.sender.id != message.sender.id) {
      flush(key);
    }
    final now = _clock.elapsed();
    final batch = _open.putIfAbsent(key, () => _Batch(now));
    batch.messages.add(message);
    batch.timer?.cancel();
    final left = _longest - (now - batch.openedAt);
    if (batch.messages.length >= _maxMessages || left <= Duration.zero) {
      flush(key);
    } else {
      batch.timer = Timer(left < _quiet ? left : _quiet, () => flush(key));
    }
    return batch.done.future;
  }

  /// Gives the message that [edit] is about its new words, if it still waits.
  /// Completes like [add] does for it. Null when it is not here.
  Future<void>? correct(MessageEdited edit) {
    final batch = _open[keyOf(edit.chat)];
    if (batch == null || batch.messages.first.sender.id != edit.sender.id) {
      return null;
    }
    final index = batch.messages.indexWhere(
      (message) => message.id == edit.originalId,
    );
    if (index < 0) return null;
    batch.messages[index] = batch.messages[index].saying(edit.text);
    return batch.done.future;
  }

  /// Whether [message] follows another one of the same person that still waits.
  bool isContinuedBy(MessageReceived message) =>
      _open[keyOf(message.chat)]?.messages.last.sender.id == message.sender.id;

  /// Hands over the batch of a chat now, before something that must come after
  /// it.
  void flush(ChatKey key) {
    final batch = _open.remove(key);
    if (batch == null) return;
    batch.timer?.cancel();
    batch.done.complete(_onBatch(batch.messages));
  }

  void flushAll() => [..._open.keys].forEach(flush);
}

final class _Batch {
  _Batch(this.openedAt);

  final Duration openedAt;
  final List<MessageReceived> messages = [];
  final Completer<void> done = Completer();
  Timer? timer;
}
