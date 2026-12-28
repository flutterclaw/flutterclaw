import 'package:fc_core/fc_core.dart';

import '../path_stream.dart';

/// Joins the pieces of text of a turn: the first of a burst leaves at once, the
/// rest every [window], so that the radio is not woken for each token.
final class DeltaJoiner {
  DeltaJoiner(
    void Function(String text) emit, {
    required Duration window,
    required this._paths,
  }) : _joined = Coalescer<String>(
         window: window,
         onFlush: emit,
         merge: (pending, next) => '$pending$next',
       );

  final Coalescer<String> _joined;
  final PathStream _paths;
  int _segment = -1;
  bool _hasText = false;
  bool _hasSent = false;
  bool _isNewParagraph = false;

  /// Whether any text went in.
  bool get hasText => _hasText;

  /// Adds a piece of [segment], as the model wrote it. A new segment starts a
  /// new paragraph.
  void add(String text, {required int segment}) {
    if (text.isEmpty) return;
    if (_hasText && segment != _segment) {
      _push(_paths.close());
      _isNewParagraph = true;
    }
    _segment = segment;
    _hasText = true;
    _push(_paths.add(text));
  }

  void _push(String text) {
    if (text.isEmpty) return;
    _joined.add(_isNewParagraph && _hasSent ? '\n\n$text' : text);
    _isNewParagraph = false;
    _hasSent = true;
  }

  /// Sends what is waiting. Call it before any other frame.
  void flush() => _joined.flush();

  /// Ends a segment: what waited because it looked like the beginning of a path
  /// is sent too.
  void seal() {
    _push(_paths.close());
    flush();
  }

  void dispose() => _joined.dispose();
}
