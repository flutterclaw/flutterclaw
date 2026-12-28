import 'package:flutter/foundation.dart';

import '../material/step_clock.dart';

/// The text of a reply that is still arriving.
///
/// Lives outside of the list of messages, so that only the reply itself is built
/// again when words arrive. The first words are shown at once; after that
/// listeners hear eight times a second at most, with a step of the [StepClock].
/// So words that arrive while the orb breathes need no picture of their own.
/// Nothing runs once no words come.
final class FcReplyStream extends ChangeNotifier {
  FcReplyStream({this._text = ''});

  final _buffer = StringBuffer();
  String _text;
  var _isPaced = false;
  var _done = false;

  /// Everything that has arrived.
  String get text {
    if (_buffer.isNotEmpty) {
      _text += _buffer.toString();
      _buffer.clear();
    }
    return _text;
  }

  /// No more text will come.
  bool get done => _done;

  /// Adds what arrived.
  void add(String delta) {
    assert(!_done, 'The reply has ended');
    if (delta.isEmpty) return;
    _buffer.write(delta);
    if (_isPaced || !hasListeners) return;
    final waits = StepClock.instance.isRunning && _text.isNotEmpty;
    _isPaced = true;
    StepClock.instance.add(_step, every: 3);
    if (!waits) notifyListeners();
  }

  void _step() {
    // Without anybody who reads them the words would wait here for ever, and the
    // clock with them. Whoever comes later reads all of it.
    if (_buffer.isEmpty || !hasListeners) return _rest();
    notifyListeners();
  }

  void _rest() {
    _isPaced = false;
    StepClock.instance.remove(_step);
  }

  /// Puts [whole] in place of what arrived. The reply goes on.
  void replace(String whole) {
    assert(!_done, 'The reply has ended');
    if (whole == text) return;
    _rest();
    _buffer.clear();
    _text = whole;
    notifyListeners();
  }

  /// Puts the final text in place of what arrived, if it differs, and ends it.
  void finish([String? finalText]) {
    if (_done) return;
    _done = true;
    _rest();
    if (finalText != null) {
      _buffer.clear();
      _text = finalText;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _rest();
    super.dispose();
  }
}
