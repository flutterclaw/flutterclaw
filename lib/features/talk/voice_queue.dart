import 'dart:async';
import 'dart:collection';

import '../../app/services/speech.dart';

/// Says sentences one after the other, without a gap between them, and can stop
/// and go on.
final class VoiceQueue {
  VoiceQueue(this._speech, {required this.onStart, required this.onEmpty});

  final Speech _speech;

  /// A sentence is being said from now on. Not called again for one that was
  /// interrupted and is repeated.
  final void Function(String sentence) onStart;
  final void Function() onEmpty;

  final Queue<String> _waiting = Queue();

  /// With the voice of the system. The first one is being said.
  final Queue<String> _given = Queue();

  bool _isOpen = false;
  bool _repeats = false;
  int _run = 0;

  /// The voice gets one sentence ahead, so that it does not stop in between.
  static const int _ahead = 2;

  bool get isEmpty => _waiting.isEmpty && _given.isEmpty;

  /// Says them when it is [open], otherwise keeps them until then.
  void add(Iterable<String> sentences) {
    _waiting.addAll(sentences);
    _feed();
  }

  /// Speaks until there is nothing left.
  void open() {
    _isOpen = true;
    _feed();
  }

  /// Stops at once. The sentence that was interrupted comes again after [open].
  Future<void> pause() {
    _isOpen = false;
    _run++;
    if (_given.isEmpty) return Future.value();
    _repeats = true;
    for (final sentence in _given.toList().reversed) {
      _waiting.addFirst(sentence);
    }
    _given.clear();
    return _speech.hush();
  }

  /// Stops at once and forgets the rest.
  Future<void> clear() {
    final hushed = pause();
    _waiting.clear();
    _repeats = false;
    return hushed;
  }

  void _feed() {
    while (_isOpen && _given.length < _ahead && _waiting.isNotEmpty) {
      final sentence = _waiting.removeFirst();
      _given.add(sentence);
      if (_given.length == 1) _start(sentence);
      unawaited(_say(sentence));
    }
  }

  void _start(String sentence) {
    if (!_repeats) onStart(sentence);
    _repeats = false;
  }

  Future<void> _say(String sentence) async {
    final run = _run;
    try {
      await _speech.say(sentence);
    } on Exception {
      // Without a voice it can still be read.
    }
    if (run != _run) return;
    _given.removeFirst();
    if (_given.isNotEmpty) _start(_given.first);
    _feed();
    if (!isEmpty) return;
    _isOpen = false;
    onEmpty();
  }
}
