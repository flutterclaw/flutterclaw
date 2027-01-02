import 'dart:math';

import 'inline_markdown.dart';
import 'rich_text.dart';

/// Turns the Markdown that models write into styled text that messaging services
/// can show.
///
/// Headings become bold lines, list markers become bullets, tables become
/// aligned code blocks and quotes are flattened to one level.
RichText parseMarkdown(String source) {
  final lines = source.replaceAll('\r\n', '\n').split('\n');
  return _blocks(lines, depth: 0).trimmed();
}

// Each of them reads a line once, however long it is and whatever it holds.
final _fence = RegExp(r'^( {0,3})(`{3,}|~{3,}(?!~))([^`]*)$');
final _heading = RegExp(r'^ {0,3}#{1,6}[ \t]+(.*)$');
final _headingEnd = RegExp(r'(?:^|[ \t])#+$');
final _rule = RegExp(r'^ {0,3}([-*_])(?:[ \t]*\1){2,}[ \t]*$');
final _quote = RegExp(r'^ {0,3}> ?(.*)$');
final _bullet = RegExp(r'^([ \t]*)[-*+][ \t]+(?:\[([ xX])\][ \t]+)?(.*)$');
final _dividerCell = RegExp(r'^[ \t]*:?-+:?[ \t]*$');
final _blank = RegExp(r'^\s*(?:<br[ \t]*/?>\s*)*$', caseSensitive: false);

/// The line that ends the code block which [fence] opened.
RegExp _closing(Match fence) => RegExp(
  '^ {0,3}${RegExp.escape(fence[2]![0])}{${fence[2]!.length},}[ \t]*\$',
);

bool _startsTable(List<String> lines, int i) =>
    i + 1 < lines.length &&
    lines[i].contains('|') &&
    lines[i + 1].contains('|') &&
    _columns(lines[i + 1]).every(_dividerCell.hasMatch);

/// The line after the table that starts at [i].
int _tableEnd(List<String> lines, int i) {
  var end = i + 2;
  while (end < lines.length &&
      lines[end].contains('|') &&
      lines[end].trim().isNotEmpty) {
    end++;
  }
  return end;
}

bool _isPlain(List<String> lines, int i) {
  final line = lines[i];
  return !_blank.hasMatch(line) &&
      !_fence.hasMatch(line) &&
      !_heading.hasMatch(line) &&
      !_rule.hasMatch(line) &&
      !_quote.hasMatch(line) &&
      !_bullet.hasMatch(line) &&
      !_startsTable(lines, i);
}

RichText _blocks(List<String> lines, {required int depth}) {
  final out = RichBuilder();
  var i = 0;
  var blanks = 0;
  while (i < lines.length) {
    final line = lines[i];
    if (_blank.hasMatch(line)) {
      blanks++;
      i++;
      continue;
    }
    if (out.length > 0) out.write(blanks > 0 ? '\n\n' : '\n');
    blanks = 0;
    final start = out.length;
    final fence = _fence.firstMatch(line);
    if (fence != null) {
      final indent = fence[1]!.length;
      final close = _closing(fence);
      final code = <String>[];
      // A block the model never closed runs to the end.
      for (i++; i < lines.length && !close.hasMatch(lines[i]); i++) {
        var skip = 0;
        while (skip < min(indent, lines[i].length) && lines[i][skip] == ' ') {
          skip++;
        }
        code.add(lines[i].substring(skip));
      }
      i++;
      final info = fence[3]!.trim();
      if (code.every((line) => line.trim().isEmpty)) {
        // Nothing inside: what stands behind the fence is the text.
        out.add(parseInlineMarkdown(info));
        continue;
      }
      final language = info.split(RegExp(r'\s')).first;
      out
        ..write(code.join('\n'))
        ..mark(
          TextStyleKind.pre,
          start,
          detail: language.isEmpty ? null : language,
        );
    } else if (_startsTable(lines, i)) {
      final end = _tableEnd(lines, i);
      out
        ..write(
          _table([
            _cells(lines[i]),
            for (final row in lines.getRange(i + 2, end)) _cells(row),
          ]),
        )
        ..mark(TextStyleKind.pre, start);
      i = end;
    } else if (_quote.hasMatch(line) && depth < 2) {
      final quoted = <String>[];
      while (i < lines.length && _quote.hasMatch(lines[i])) {
        quoted.add(_quote.firstMatch(lines[i++])![1]!);
      }
      final inner = _blocks(quoted, depth: depth + 1);
      out
        ..add(
          RichText(inner.text, [
            ...inner.spans.where((span) => span.style != TextStyleKind.quote),
          ]),
        )
        ..mark(TextStyleKind.quote, start);
    } else if (_heading.firstMatch(line) case final heading?) {
      out
        ..add(
          parseInlineMarkdown(
            heading[1]!.trimRight().replaceFirst(_headingEnd, '').trimRight(),
          ),
        )
        ..mark(TextStyleKind.bold, start);
      i++;
    } else if (_rule.hasMatch(line)) {
      out.write('───');
      i++;
    } else if (_bullet.firstMatch(line) case final item?) {
      final box = switch (item[2]) {
        null => '•',
        ' ' => '☐',
        _ => '☑',
      };
      out
        ..write('${item[1]}$box ')
        ..add(parseInlineMarkdown(item[3]!));
      i++;
    } else {
      // Emphasis may run over the lines of a paragraph.
      final paragraph = [line];
      for (i++; i < lines.length && _isPlain(lines, i); i++) {
        paragraph.add(lines[i]);
      }
      out.add(parseInlineMarkdown(paragraph.join('\n')));
    }
  }
  return out.build();
}

/// The cells of a table as text: code blocks hold no styles and no links.
List<String> _cells(String row) => [
  for (final cell in _columns(row))
    parseInlineMarkdown(cell.trim()).withAddresses().text.replaceAll('\n', ' '),
];

List<String> _columns(String row) {
  var text = row.trim();
  if (text.startsWith('|')) text = text.substring(1);
  if (text.endsWith('|') && !text.endsWith(r'\|')) {
    text = text.substring(0, text.length - 1);
  }
  return text.split(RegExp(r'(?<!\\)\|'));
}

String _table(List<List<String>> rows) {
  final columns = rows.fold(0, (count, row) => max(count, row.length));
  final widths = List.filled(columns, 1);
  for (final row in rows) {
    for (var c = 0; c < row.length; c++) {
      widths[c] = max(widths[c], row[c].runes.length);
    }
  }
  String format(List<String> row) => [
    for (var c = 0; c < columns; c++)
      (c < row.length ? row[c] : '') +
          ' ' * (widths[c] - (c < row.length ? row[c].runes.length : 0)),
  ].join(' | ').trimRight();
  return [
    format(rows.first),
    [for (final width in widths) '-' * width].join('-+-'),
    for (final row in rows.skip(1)) format(row),
  ].join('\n');
}

/// Markdown for a service that draws it, but neither tables nor `<br>`.
///
/// A small table becomes an aligned code block. In a larger one the lines would
/// wrap on a phone, so that each row becomes a list with the headings of its
/// columns.
String withoutTables(String source) =>
    _withoutTables(source.replaceAll('\r\n', '\n').split('\n'), depth: 0);

String _withoutTables(List<String> lines, {required int depth}) {
  final out = <String>[];
  var i = 0;
  while (i < lines.length) {
    final line = lines[i];
    if (_fence.firstMatch(line) case final fence?) {
      final close = _closing(fence);
      do {
        out.add(lines[i++]);
      } while (i < lines.length && !close.hasMatch(lines[i]));
      if (i < lines.length) out.add(lines[i++]);
    } else if (_startsTable(lines, i)) {
      final end = _tableEnd(lines, i);
      // Between blank lines, where a long text is cut first.
      if (out.isNotEmpty && out.last.trim().isNotEmpty) out.add('');
      out.add(_smallTable(lines, i, end) ?? _listOfRows(lines, i, end));
      if (end < lines.length && lines[end].trim().isNotEmpty) out.add('');
      i = end;
    } else if (depth < 2 && _quote.hasMatch(line)) {
      final quoted = <String>[];
      while (i < lines.length && _quote.hasMatch(lines[i])) {
        quoted.add(_quote.firstMatch(lines[i++])![1]!);
      }
      final inner = _withoutTables(quoted, depth: depth + 1);
      out.addAll(
        inner == quoted.join('\n')
            ? lines.getRange(i - quoted.length, i)
            : inner.split('\n').map((line) => '> $line'),
      );
    } else {
      out.add(_blank.hasMatch(line) ? '' : replaceBreaks(line, '\n'));
      i++;
    }
  }
  return out.join('\n');
}

/// What fits on a line of code on a phone.
const _narrow = 32;

/// So small that a cut between blank lines never has to fall into one.
const _longestBlock = 900;

/// The end of a code block, mentions and the like, which are not drawn in code,
/// and characters that are wider than others, which do not align.
final _notInCode = RegExp(
  '```|<(?:[@#:]|a:|t:)|[\u2e80-\u{10ffff}]',
  unicode: true,
);

/// The table as aligned code, or null if that is too wide for a phone. Each
/// block of a long one has the headings.
String? _smallTable(List<String> lines, int from, int end) {
  final table = _table([
    _cells(lines[from]),
    for (final row in lines.getRange(from + 2, end)) _cells(row),
  ]);
  if (table.contains(_notInCode)) return null;
  final [head, divider, ...rows] = table.split('\n');
  if (rows.isNotEmpty && divider.length > _narrow) return null;
  final blocks = [StringBuffer('```\n$head\n$divider')];
  for (final row in rows) {
    if (blocks.last.length + row.length > _longestBlock) {
      blocks.add(StringBuffer('```\n$head\n$divider'));
    }
    blocks.last.write('\n$row');
  }
  return blocks.map((block) => '$block\n```').join('\n\n');
}

String _listOfRows(List<String> lines, int from, int end) {
  final heads = [
    for (final cell in _columns(lines[from])) _notBold(_cellSource(cell, ' ')),
  ];
  if (end == from + 2) return lines[from];
  final out = <String>[];
  for (final row in lines.getRange(from + 2, end)) {
    final cells = _columns(row);
    final title = _title(heads.first, _cellSource(cells.first, ' '));
    out.add(
      [
        if (title.isNotEmpty) title,
        for (var c = 1; c < max(heads.length, cells.length); c++)
          if (_labeled(
                c < heads.length ? heads[c] : '',
                c < cells.length ? _cellSource(cells[c], '\n  ') : '',
              )
              case final item when item.isNotEmpty)
            '- $item',
      ].join('\n'),
    );
  }
  return out.where((row) => row.isNotEmpty).join('\n\n');
}

/// An empty cell keeps its heading: that there is nothing also says something.
String _labeled(String head, String cell) =>
    [if (head.isNotEmpty) '$head:', if (cell.isNotEmpty) cell].join(' ');

String _title(String head, String cell) {
  final plain = _labeled(head, _notBold(cell));
  return plain.isEmpty || plain.contains('**')
      ? _labeled(head, cell)
      : '**$plain**';
}

String _notBold(String cell) =>
    cell.length > 4 && cell.startsWith('**') && cell.endsWith('**')
    ? cell.substring(2, cell.length - 2)
    : cell;

/// A cell outside of its table, with its marks. Only in a table a pipe inside of
/// code needs a backslash.
String _cellSource(String cell, String lineBreak) {
  final source = replaceBreaks(cell.trim(), lineBreak);
  return source.contains('`') ? source.replaceAll(r'\|', '|') : source;
}
