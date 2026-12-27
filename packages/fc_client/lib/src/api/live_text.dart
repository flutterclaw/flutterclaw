import 'dart:async';

/// A text that grows while a model writes it.
final class LiveText {
  LiveText([String text = '']) : _text = StringBuffer(text);

  StringBuffer _text;
  final StreamController<TextChange> _changes = StreamController.broadcast(
    sync: true,
  );
  bool _isDone = false;

  /// Everything so far.
  String get text => _text.toString();

  int get length => _text.length;

  /// Nothing more will come.
  bool get isDone => _isDone;

  /// What happens from now on. Ends when the text is complete.
  Stream<TextChange> get changes => _changes.stream;

  void add(String piece) {
    if (_isDone || piece.isEmpty) return;
    _text.write(piece);
    _changes.add(TextAdded(piece));
  }

  /// The machine changed its mind, or a part was missed.
  void replace(String whole) {
    if (_isDone) return;
    _text = StringBuffer(whole);
    _changes.add(TextReplaced(whole));
  }

  /// Completes the text, with [whole] if that differs from what arrived.
  void finish([String? whole]) {
    if (_isDone) return;
    if (whole != null && whole != text) replace(whole);
    _isDone = true;
    unawaited(_changes.close());
  }
}

sealed class TextChange {
  const TextChange();
}

final class TextAdded extends TextChange {
  const TextAdded(this.piece);

  final String piece;
}

final class TextReplaced extends TextChange {
  const TextReplaced(this.whole);

  final String whole;
}
