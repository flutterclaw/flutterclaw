import 'package:fc_core/fc_core.dart';

/// Joins the pieces of text of a turn: the first of a burst leaves at once, the
/// rest every [window], so that the radio is not woken for each token.
final class DeltaJoiner {
  DeltaJoiner(
    void Function(String text) emit, {
    Duration window = const Duration(milliseconds: 60),
  }) : _joined = Coalescer<String>(
         window: window,
         onFlush: emit,
         merge: (pending, next) => '$pending$next',
       );

  final Coalescer<String> _joined;
  int _segment = -1;
  bool _hasText = false;

  /// Whether any text went in.
  bool get hasText => _hasText;

  /// Adds a piece of [segment]. A new segment starts a new paragraph.
  void add(String text, {required int segment}) {
    if (text.isEmpty) return;
    final isNewParagraph = _hasText && segment != _segment;
    _segment = segment;
    _hasText = true;
    _joined.add(isNewParagraph ? '\n\n$text' : text);
  }

  /// Sends what is waiting. Call it before any other frame.
  void flush() => _joined.flush();

  void dispose() => _joined.dispose();
}
