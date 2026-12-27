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

bool _startsTable(List<String> lines, int i) =>
    i + 1 < lines.length &&
    lines[i].contains('|') &&
    lines[i + 1].contains('|') &&
    _columns(lines[i + 1]).every(_dividerCell.hasMatch);

bool _isPlain(List<String> lines, int i) {
  final line = lines[i];
  return line.trim().isNotEmpty &&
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
    if (line.trim().isEmpty) {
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
      final marker = fence[2]!;
      final close = RegExp(
        '^ {0,3}${RegExp.escape(marker[0])}{${marker.length},}[ \t]*\$',
      );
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
      final rows = [_cells(lines[i])];
      for (
        i += 2;
        i < lines.length &&
            lines[i].contains('|') &&
            lines[i].trim().isNotEmpty;
        i++
      ) {
        rows.add(_cells(lines[i]));
      }
      out
        ..write(_table(rows))
        ..mark(TextStyleKind.pre, start);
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
    parseInlineMarkdown(cell.trim()).withAddresses().text,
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
