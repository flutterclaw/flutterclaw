import 'package:flutter/foundation.dart';

/// What a [MarkdownBlock] is, as far as its first line tells.
enum MarkdownBlockKind {
  /// Paragraphs, quotes, tables and everything else the parser decides.
  flow,

  /// One item of an outermost list, with everything that is nested in it. Every
  /// item is a block, so that a long list grows without being laid out again.
  item,

  /// Code between fences. Never goes through the parser.
  code,

  /// A formula on its own lines.
  math,
}

/// A piece of Markdown that can be parsed and laid out without its neighbors.
@immutable
final class MarkdownBlock {
  const MarkdownBlock({
    required this.kind,
    required this.source,
    this.language = '',
    this.number,
    this.continuesList = false,
    this.loose = false,
    this.closed = true,
  });

  final MarkdownBlockKind kind;

  /// Lines without the last line break. For code and formulas only the inside.
  final String source;

  /// The word after the opening fence, in lower case.
  final String language;

  /// Of an item of a numbered list. Counted, because `1. 1. 1.` is a valid list.
  final int? number;

  /// An item of the same list as the block before.
  final bool continuesList;

  /// A blank line separates it from the block before. Gives lists more air.
  final bool loose;

  /// Nothing that arrives later can change it.
  final bool closed;

  @override
  bool operator ==(Object other) =>
      other is MarkdownBlock &&
      other.kind == kind &&
      other.source == source &&
      other.language == language &&
      other.number == number &&
      other.continuesList == continuesList &&
      other.loose == loose &&
      other.closed == closed;

  @override
  int get hashCode => Object.hash(kind, source, language, number, closed);

  @override
  String toString() =>
      '${kind.name}${number == null ? '' : ' $number'}${closed ? '' : ' open'}'
      '${language.isEmpty ? '' : ' $language'}: $source';
}

/// Splits a growing Markdown text into blocks and looks at every line once.
///
/// The boundaries are those of CommonMark with one liberty: a bullet that is
/// indented by two columns below a numbered item belongs to that item, although
/// the item needs three. Models write it that way.
final class MarkdownSplitter {
  MarkdownSplitter();

  MarkdownSplitter._copy(MarkdownSplitter other)
    : _kind = other._kind,
      _language = other._language,
      _number = other._number,
      _continuesList = other._continuesList,
      _loose = other._loose,
      _blanks = other._blanks,
      _fence = other._fence,
      _fenceIndent = other._fenceIndent,
      _mathEnd = other._mathEnd,
      _marker = other._marker,
      _content = other._content,
      _shift = other._shift,
      _shiftFrom = other._shiftFrom,
      _innerFence = other._innerFence {
    _lines.addAll(other._lines);
  }

  final _closed = <MarkdownBlock>[];
  final _lines = <String>[];

  /// The line that has not ended yet.
  var _partial = '';

  MarkdownBlockKind? _kind;
  var _language = '';
  int? _number;
  var _continuesList = false;
  var _loose = false;

  /// Blank lines since the last line of the open block.
  var _blanks = 0;

  // Of an open fence: the fence itself and the indentation to remove.
  var _fence = '';
  var _fenceIndent = 0;

  /// What ends an open formula.
  var _mathEnd = '';

  // Of an open item: its marker without the number, the column of its content,
  // and how far lines from a certain column on are moved to the right.
  var _marker = '';
  var _content = 0;
  var _shift = 0;
  var _shiftFrom = 0;
  String? _innerFence;

  static final _fenceStart = RegExp(r'^( {0,3})(`{3,}|~{3,})(.*)$');
  static final _innerFenceStart = RegExp(r'^\s*(`{3,}|~{3,})(.*)$');
  static final _item = RegExp(
    r'^ {0,3}(?:(\d{1,9})([.)])|([-+*]))(?:([ \t]+)(\S)?|$)',
  );
  static final _heading = RegExp(r'^ {0,3}#{1,6}(?:\s|$)');
  static final _rule = RegExp(r'^ {0,3}([-*_])[ \t]*(?:\1[ \t]*){2,}$');
  static final _underline = RegExp(r'^ {0,3}(?:=+|-+)\s*$');
  static final _mathStart = RegExp(r'^\s*(\$\$|\\\[)(.*)$');

  /// A line that could still become something else: a marker without its text.
  static final _undecided = RegExp(
    r'^[\s>]*(?:[-+*]|\d{1,9}[.)]?|#{1,6}|`+|~+|=+|-[-\s]*|\*[*\s]*|_[_\s]*|'
    r'\$\$?|\\\[?|\|[|:\-\s]*|[-+*]\s+\[[ xX]?\]?)?\s*$',
  );

  /// The blocks that will never change, in order.
  List<MarkdownBlock> get closed => _closed;

  /// What the text after the last closed block looks like if it ended here,
  /// without markers that say nothing yet. The last one is open.
  List<MarkdownBlock> tail() {
    final copy = MarkdownSplitter._copy(this);
    if (_shows(_partial)) copy._line(_partial);
    final open = copy._kind;
    final blocks = copy._closed;
    if (open != null) {
      blocks.add(copy._block(open, closed: false));
    } else if (blocks.isNotEmpty) {
      final last = blocks.removeLast();
      blocks.add(
        MarkdownBlock(
          kind: last.kind,
          source: last.source,
          language: last.language,
          number: last.number,
          continuesList: last.continuesList,
          loose: last.loose,
          closed: false,
        ),
      );
    }
    return blocks;
  }

  bool _shows(String partial) => switch (_kind) {
    MarkdownBlockKind.code =>
      partial.trim().isEmpty || partial.trim().replaceAll(_fence[0], '') != '',
    MarkdownBlockKind.math =>
      partial.trim().isNotEmpty && !_mathEnd.startsWith(partial.trim()),
    // The columns of a table are known when its first line is complete.
    null || MarkdownBlockKind.flow
        when partial.trimLeft().startsWith('|') && !_inTable =>
      false,
    null || MarkdownBlockKind.flow || MarkdownBlockKind.item =>
      _innerFence != null
          ? partial.trim().replaceAll(_innerFence![0], '') != ''
          : !_undecided.hasMatch(partial) &&
                _innerFenceStart.firstMatch(partial) == null,
  };

  bool get _inTable =>
      _kind == MarkdownBlockKind.flow &&
      _lines.first.trimLeft().startsWith('|');

  /// Adds text that follows what was added before.
  void add(String text) {
    var start = 0;
    while (true) {
      final end = text.indexOf('\n', start);
      if (end < 0) break;
      final line = _partial + text.substring(start, end);
      _partial = '';
      _line(line.endsWith('\r') ? line.substring(0, line.length - 1) : line);
      start = end + 1;
    }
    _partial += text.substring(start);
  }

  /// Closes what is open. Nothing may be added after it.
  void finish() {
    if (_partial.isNotEmpty) {
      final line = _partial;
      _partial = '';
      _line(line);
    }
    _close();
  }

  MarkdownBlock _block(MarkdownBlockKind kind, {required bool closed}) =>
      MarkdownBlock(
        kind: kind,
        source: _lines.join('\n'),
        language: _language,
        number: _number,
        continuesList: _continuesList,
        loose: _loose,
        closed: closed,
      );

  void _close() {
    final kind = _kind;
    if (kind == null) return;
    _closed.add(_block(kind, closed: true));
    _lines.clear();
    _kind = null;
    _language = '';
    _innerFence = null;
    _shift = 0;
  }

  void _line(String line) {
    switch (_kind) {
      case MarkdownBlockKind.code:
        if (_endsFence(line, _fence)) {
          _close();
        } else {
          _lines.add(_dedent(line, _fenceIndent));
        }
      case MarkdownBlockKind.math:
        final end = line.indexOf(_mathEnd);
        if (end < 0) {
          _lines.add(line);
        } else {
          if (end > 0) _lines.add(line.substring(0, end));
          _close();
        }
      case MarkdownBlockKind.item:
        _inItem(line);
      case MarkdownBlockKind.flow:
        _inFlow(line);
      case null:
        if (line.trim().isEmpty) {
          _blanks++;
        } else {
          _start(line);
        }
    }
  }

  void _inFlow(String line) {
    if (line.trim().isEmpty) {
      _close();
      _blanks = 1;
      return;
    }
    final first = _lines.first.trimLeft();
    final quote = first.startsWith('>');
    if (quote && line.trimLeft().startsWith('>')) {
      _lines.add(line);
    } else if (!quote && _underline.hasMatch(line)) {
      // Makes a heading of the paragraph above.
      _lines.add(line);
      _close();
    } else if (_interrupts(line) ||
        (!_inTable && line.trimLeft().startsWith('|'))) {
      _close();
      _start(line);
    } else {
      _lines.add(line);
    }
  }

  void _inItem(String line) {
    if (line.trim().isEmpty) {
      _blanks++;
      return;
    }
    final indent = _indentOf(line);
    if (_innerFence case final fence? when indent >= _content || _blanks == 0) {
      _append(line);
      if (_endsFence(line.trimLeft(), fence)) _innerFence = null;
      return;
    }
    if (indent < _content) {
      final match = _item.firstMatch(line);
      if (match != null && !_rule.hasMatch(line)) {
        final marker = match[2] ?? match[3]!;
        final number = _number;
        final same = marker == _marker;
        if (indent >= 2 && !same && match[5] != null) {
          _shift = _content - indent;
          _shiftFrom = indent;
          _append(line);
          return;
        }
        _close();
        _start(line, after: same ? (number: number) : null);
        return;
      }
      if (_shift > 0 && indent >= _shiftFrom) {
        _append(line);
        return;
      }
      if (_blanks > 0 || _interrupts(line)) {
        _close();
        _start(line);
        return;
      }
    }
    _append(line);
  }

  void _append(String line) {
    for (; _blanks > 0; _blanks--) {
      _lines.add('');
    }
    _lines.add(_shift > 0 ? '${' ' * _shift}$line' : line);
    _innerFence ??= _innerFenceStart.firstMatch(line)?[1];
  }

  /// Opens a block with its first line. [after] is the item before in the same
  /// list.
  void _start(String line, {({int? number})? after}) {
    _loose = _blanks > 0;
    _blanks = 0;
    _continuesList = after != null;
    _number = null;
    if (_fenceStart.firstMatch(line) case final match?
        when match[2]![0] == '~' || !match[3]!.contains('`')) {
      _kind = MarkdownBlockKind.code;
      _fence = match[2]!;
      _fenceIndent = match[1]!.length;
      _language = match[3]!.trim().split(RegExp(r'[\s{]')).first.toLowerCase();
      return;
    }
    if (_mathStart.firstMatch(line) case final match?) {
      final end = match[1] == r'$$' ? r'$$' : r'\]';
      final rest = match[2]!;
      final close = rest.indexOf(end);
      if (close < 0) {
        _kind = MarkdownBlockKind.math;
        _mathEnd = end;
        if (rest.trim().isNotEmpty) _lines.add(rest);
        return;
      }
      if (rest.substring(close + end.length).trim().isEmpty) {
        _kind = MarkdownBlockKind.math;
        _lines.add(rest.substring(0, close));
        _close();
        return;
      }
    }
    _lines.add(line);
    if (_heading.hasMatch(line) || _rule.hasMatch(line)) {
      _kind = MarkdownBlockKind.flow;
      _close();
      return;
    }
    if (_item.firstMatch(line) case final match?) {
      _kind = MarkdownBlockKind.item;
      _marker = match[2] ?? match[3]!;
      if (match[1] case final digits?) {
        _number = after?.number != null
            ? after!.number! + 1
            : int.parse(digits);
      }
      final gap = match[4]?.length ?? 0;
      final markerEnd = match.end - gap - (match[5]?.length ?? 0);
      // Without text, or with code after the marker, one space counts.
      _content = markerEnd + (match[5] == null || gap > 4 ? 1 : gap);
      _innerFence = _innerFenceStart.firstMatch(line.substring(markerEnd))?[1];
      return;
    }
    _kind = MarkdownBlockKind.flow;
  }

  /// Whether [line] ends a paragraph without a blank line before it.
  static bool _interrupts(String line) {
    if (_heading.hasMatch(line) ||
        _rule.hasMatch(line) ||
        _fenceStart.hasMatch(line)) {
      return true;
    }
    final text = line.trimLeft();
    if (text.startsWith('>') ||
        text.startsWith(r'$$') ||
        text.startsWith(r'\[')) {
      return true;
    }
    final item = _item.firstMatch(line);
    // As in CommonMark: a year at the start of a line is not a list.
    return item?[5] != null && (item![1] == null || item[1] == '1');
  }

  static bool _endsFence(String line, String fence) {
    final text = line.trim();
    if (text.length < fence.length || _indentOf(line) > 3) return false;
    for (var i = 0; i < text.length; i++) {
      if (text[i] != fence[0]) return false;
    }
    return true;
  }

  static int _indentOf(String line) {
    var columns = 0;
    for (final unit in line.codeUnits) {
      if (unit == 0x20) {
        columns++;
      } else if (unit == 0x09) {
        columns += 4 - columns % 4;
      } else {
        break;
      }
    }
    return columns;
  }

  static String _dedent(String line, int columns) {
    var start = 0;
    while (start < columns && start < line.length && line[start] == ' ') {
      start++;
    }
    return line.substring(start);
  }
}
