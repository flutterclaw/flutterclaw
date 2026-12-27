import '../../text_window.dart';

/// Collects the text of a document up to a limit.
final class PageWriter {
  PageWriter(this.maxChars);

  final int maxChars;
  final StringBuffer _out = StringBuffer();
  int _blankLines = 2;

  /// Whether the limit was reached. Whoever reads the document can stop then.
  bool get isFull => _out.length >= maxChars;

  /// Adds a paragraph or a row. Empty ones are kept only as a gap.
  void line(String text) {
    if (isFull) return;
    final clean = text.replaceAll(_controls, '').trimRight();
    if (clean.trim().isEmpty) return gap();
    _out.writeln(safeHead(clean, maxChars - _out.length));
    _blankLines = 0;
  }

  /// One empty line, however often it is asked for.
  void gap() {
    if (_blankLines > 0) return;
    _out.writeln();
    _blankLines++;
  }

  @override
  String toString() => _out.toString().trimRight();

  static final RegExp _controls = RegExp('[\u0000-\u0008\u000b-\u001f]');
}

/// Writes the cells of a table row so that a line break or a bar in one of them
/// cannot pass for another cell.
String tableRow(Iterable<String> cells) =>
    '| ${cells.map((cell) => cell.replaceAll(RegExp(r'\s*\n\s*'), ' ').replaceAll('|', r'\|').trim()).join(' | ')} |';
