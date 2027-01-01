/// Takes tool calls out of the text of an answer.
///
/// Some servers do not read the calls of a model and pass its markup on as text.
/// Nobody should see that, and nothing of it is run: it may as well be quoted
/// from a page the model has read. The model is asked to call the tool properly
/// instead, see [hasDropped].
///
/// Only a block that begins a line counts, and none inside a code fence: there
/// the model is showing the markup to somebody.
final class CallTagFilter {
  /// Text that cannot be judged yet: the start of a line that may become a tag.
  String _held = '';
  bool _isLineStart = true;

  /// The code fence the text is in, one character of it.
  String? _fence;

  /// Blank lines between two calls are not part of the answer.
  bool _isAfterCall = false;

  /// What ends the block the text is in.
  RegExp? _closing;
  final StringBuffer _block = StringBuffer();
  String _blockEnd = '';
  bool _isNative = false;

  /// Whether the answer contained a call that was left out.
  bool get hasDropped => _hasDropped;
  bool _hasDropped = false;

  /// Whether a call is being written.
  bool get isInCall => _closing != null;

  static const List<String> _names = [
    'tool_call',
    'tool_calls',
    'function_call',
    'function_calls',
  ];
  static final RegExp _opening = RegExp(
    '<(${_names.join('|')})(?:[ \\t][^<>]*)?>',
  );

  /// DeepSeek's own markup: `<｜DSML｜invoke name="…">`, usually inside
  /// `<｜DSML｜function_calls>`.
  static const String _dsml = r'[|｜]{1,2}DSML[|｜]{1,2}[ \t]*';
  static final RegExp _nativeOpening = RegExp(
    '<$_dsml((?:tool_|function_)?calls|invoke)\\b[^<>]*>',
  );

  /// What can still become one of the two.
  static final RegExp _partOfTag = RegExp(
    r'<(?:$|[|｜][^<>\n]{0,200}$|[a-z_]+$|(?:tool|function)_calls?[ \t][^<>\n]{0,200}$)',
  );

  /// How a call begins: an object, a list, more tags, or a bare name with
  /// arguments in tags after it. Anything else is a sentence about the tag.
  static final RegExp _call = RegExp(r'\s*(?:[{\[<]|[\w.:-]+\s*(?:<|$))');

  static const int _longestClosing = 40;

  /// The part of the answer so far that may be shown after [text] came in.
  String add(String text) {
    final shown = StringBuffer();
    var rest = _held + text;
    _held = '';
    while (rest.isNotEmpty) {
      if (_closing != null) {
        rest = _insideBlock(rest, shown);
        continue;
      }
      if (!_isLineStart) {
        final end = rest.indexOf('\n') + 1;
        if (end == 0) {
          shown.write(rest);
          break;
        }
        shown.write(rest.substring(0, end));
        rest = rest.substring(end);
        _isLineStart = true;
        continue;
      }
      if (_isAfterCall) {
        rest = rest.trimLeft();
        if (rest.isEmpty) break;
        _isAfterCall = false;
      }
      final indent = rest.length - _withoutIndent(rest).length;
      final line = rest.substring(indent);
      if (_isUndecided(line)) {
        _held = rest;
        break;
      }
      final tag =
          _opening.matchAsPrefix(line) ?? _nativeOpening.matchAsPrefix(line);
      if (tag != null && _fence == null) {
        _open(tag);
        shown.write(rest.substring(0, indent));
        rest = line.substring(tag.end);
        continue;
      }
      _readFence(line);
      _isLineStart = false;
    }
    return '$shown';
  }

  static String _withoutIndent(String text) =>
      text.replaceFirst(RegExp(r'^[ \t]+'), '');

  bool _isUndecided(String line) =>
      line.isEmpty ||
      line.length < 3 && ('```'.startsWith(line) || '~~~'.startsWith(line)) ||
      _fence == null && _partOfTag.matchAsPrefix(line) != null;

  void _readFence(String line) {
    if (!line.startsWith('```') && !line.startsWith('~~~')) return;
    final mark = line[0];
    if (_fence == null) {
      _fence = mark;
    } else if (_fence == mark) {
      _fence = null;
    }
  }

  void _open(Match tag) {
    final name = tag[1]!;
    _isNative = tag.pattern == _nativeOpening;
    _closing = RegExp(_isNative ? '</$_dsml$name>' : '</$name>');
    _block
      ..clear()
      ..write(tag[0]);
    _blockEnd = '';
  }

  /// Collects the block. Returns what comes after it.
  String _insideBlock(String text, StringBuffer shown) {
    // The tag that ends it may have begun in the piece before.
    final seen = _blockEnd + text;
    final end = _closing!.firstMatch(seen)?.end;
    if (end == null) {
      _block.write(text);
      _blockEnd = seen.length <= _longestClosing
          ? seen
          : seen.substring(seen.length - _longestClosing);
      return '';
    }
    final after = end - _blockEnd.length;
    _block.write(text.substring(0, after));
    _close(shown);
    return text.substring(after);
  }

  void _close(StringBuffer shown) {
    final block = '$_block';
    final content = block.substring(block.indexOf('>') + 1);
    final inside = content.replaceFirst(RegExp(r'</[^<>]*>$'), '');
    _closing = null;
    if (_isNative || _call.matchAsPrefix(inside) != null) {
      _hasDropped = true;
      _isLineStart = true;
      _isAfterCall = true;
    } else {
      shown.write(block);
      _isLineStart = false;
    }
  }

  /// What was held back when the answer ended. A call without an end counts as
  /// one: it was cut off, or the model forgot the tag.
  String finish() {
    final shown = StringBuffer(_held);
    _held = '';
    if (_closing != null) _close(shown);
    return '$shown';
  }
}
