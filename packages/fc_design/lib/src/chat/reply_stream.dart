import 'dart:async';

import 'package:flutter/foundation.dart';

/// The text of a reply that is still arriving.
///
/// Lives outside of the list of messages, so that only the reply itself is built
/// again when words arrive. The first words are shown at once; after that
/// listeners hear at most once per [pace], and nothing runs in between.
final class FcReplyStream extends ChangeNotifier {
  FcReplyStream({
    this._text = '',
    this.pace = const Duration(milliseconds: 100),
  });

  final Duration pace;

  final _buffer = StringBuffer();
  String _text;
  Timer? _timer;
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
    if (_timer != null || !hasListeners) return;
    _timer = Timer(pace, () {
      _timer = null;
      if (_buffer.isNotEmpty) notifyListeners();
    });
    notifyListeners();
  }

  /// Puts [whole] in place of what arrived. The reply goes on.
  void replace(String whole) {
    assert(!_done, 'The reply has ended');
    if (whole == text) return;
    _timer?.cancel();
    _timer = null;
    _buffer.clear();
    _text = whole;
    notifyListeners();
  }

  /// Puts the final text in place of what arrived, if it differs, and ends it.
  void finish([String? finalText]) {
    if (_done) return;
    _done = true;
    _timer?.cancel();
    _timer = null;
    if (finalText != null) {
      _buffer.clear();
      _text = finalText;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
