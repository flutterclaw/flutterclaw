import 'dart:async';
import 'dart:collection';
import 'dart:isolate';

import '../json.dart';

/// Decodes the JSON messages of one connection and hands them over in the order
/// in which they came.
///
/// Small messages are decoded at once. One of [asideFrom] characters or more
/// would hold up the screen on a phone, so it is decoded in another isolate,
/// and what comes after it waits.
final class JsonLane {
  JsonLane(this._onMessage, {this.asideFrom = 48 * 1024});

  /// Decoding this much takes about 2 ms on a phone of the middle class, a
  /// quarter of a frame at 120 Hz.
  final int asideFrom;
  final void Function(JsonMessage message) _onMessage;
  final Queue<Object> _waiting = Queue();
  bool _isBusy = false;
  bool _usesHelper = false;
  bool _isClosed = false;

  void add(String text) => _enter(text);

  /// Calls [action] once everything added before has been handed over, which is
  /// at once when nothing waits.
  void afterwards(void Function() action) => _enter(action);

  /// Drops what still waits.
  void close() {
    if (_isClosed) return;
    _isClosed = true;
    _waiting.clear();
    if (_usesHelper) _Helper.leave();
  }

  void _enter(Object item) {
    if (_isClosed) return;
    _waiting.add(item);
    if (!_isBusy) _advance();
  }

  void _advance() {
    _isBusy = true;
    while (_waiting.isNotEmpty) {
      final item = _waiting.removeFirst();
      if (item is String && item.length >= asideFrom) {
        unawaited(_decodeAside(item));
        return;
      }
      try {
        item is String
            ? _onMessage(JsonMessage._decode(item))
            : (item as void Function())();
      } on Object catch (error, stack) {
        // As a stream does it: whoever listens failed, and the next message
        // still comes.
        Zone.current.handleUncaughtError(error, stack);
      }
    }
    _isBusy = false;
  }

  Future<void> _decodeAside(String text) async {
    if (!_usesHelper) {
      _usesHelper = true;
      _Helper.join();
    }
    final message = await _Helper.decode(text);
    if (_isClosed) return;
    _waiting.addFirst(() => _onMessage(message));
    _advance();
  }
}

/// A decoded message, or one that is not JSON.
final class JsonMessage {
  const JsonMessage._(this.value, this.length, {this.isBroken = false});

  factory JsonMessage._decode(String text) {
    try {
      return JsonMessage._(decodeJson(text), text.length);
    } on FormatException {
      return JsonMessage._(null, text.length, isBroken: true);
    }
  }

  final Object? value;

  /// Characters of the text.
  final int length;
  final bool isBroken;
}

/// The isolate that decodes for all lanes. It starts with the first large
/// message and ends with the last lane that had one.
final class _Helper {
  _Helper._() {
    _answers.listen(_onAnswer);
    unawaited(_start());
  }

  static _Helper? _shared;
  static int _lanes = 0;

  final ReceivePort _answers = ReceivePort('fc.json');
  final Queue<(String, Completer<JsonMessage>)> _open = Queue();
  Isolate? _isolate;
  SendPort? _port;
  bool _isGone = false;

  static void join() => _lanes += 1;

  static void leave() {
    _lanes -= 1;
    if (_lanes == 0) _shared?._end();
  }

  static Future<JsonMessage> decode(String text) {
    // It may have ended for lack of memory. The next one gets a new start.
    final helper = _shared ??= _Helper._();
    final completer = Completer<JsonMessage>();
    helper._open.add((text, completer));
    helper._port?.send(text);
    return completer.future;
  }

  Future<void> _start() async {
    try {
      final isolate = await Isolate.spawn(
        _work,
        _answers.sendPort,
        onExit: _answers.sendPort,
        debugName: 'fc.json',
      );
      _isolate = isolate;
      if (_isGone) isolate.kill();
    } on Exception {
      _end();
    }
  }

  void _onAnswer(Object? answer) {
    switch (answer) {
      case final SendPort port:
        _port = port;
        for (final (text, _) in _open) {
          port.send(text);
        }
      case final JsonMessage message when _open.isNotEmpty:
        _open.removeFirst().$2.complete(message);
      case null:
        _end();
    }
  }

  /// Decodes here what the isolate did not get to.
  void _end() {
    if (_isGone) return;
    _isGone = true;
    if (identical(_shared, this)) _shared = null;
    _answers.close();
    _isolate?.kill();
    for (final (text, completer) in _open) {
      completer.complete(JsonMessage._decode(text));
    }
    _open.clear();
  }

  static void _work(SendPort answers) {
    final questions = ReceivePort('fc.json.work');
    questions.listen(
      (text) => answers.send(JsonMessage._decode(text as String)),
    );
    answers.send(questions.sendPort);
  }
}
