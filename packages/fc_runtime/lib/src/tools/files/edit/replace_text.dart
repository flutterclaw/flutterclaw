import 'closest_place.dart';
import 'letter_codes.dart';
import 'match_strategies.dart';
import 'similar_block.dart';

/// Text to put in the place of a span of the original.
final class TextEdit {
  const TextEdit(this.start, this.end, this.text);

  final int start;
  final int end;
  final String text;
}

sealed class ReplaceOutcome {
  const ReplaceOutcome();
}

final class Replaced extends ReplaceOutcome {
  const Replaced(this.edits, {required this.strategy, this.notes = const []});

  /// In order, without overlaps.
  final List<TextEdit> edits;
  final String strategy;

  /// What the model should know about how the text was found.
  final List<String> notes;
}

/// The new text is there already, as after a call that was sent twice.
final class AlreadyReplaced extends ReplaceOutcome {
  const AlreadyReplaced();
}

final class NotReplaced extends ReplaceOutcome {
  const NotReplaced(this.reason);

  /// Says what to do differently.
  final String reason;
}

/// Finds [oldText] in [content] and says what to change, tolerating the small
/// mistakes models make when they repeat text. All texts use LF line breaks.
ReplaceOutcome replaceText(
  String content,
  String oldText,
  String newText, {
  bool replaceAll = false,
}) {
  if (oldText.trim().isEmpty) {
    return const NotReplaced(
      'old_string is empty. Set it to the exact text to replace, and read the '
      'file first if you are not sure. Use write_file to create a file or to '
      'write all of it.',
    );
  }
  if (oldText == newText) {
    return const NotReplaced(
      'old_string and new_string are the same, so nothing was changed.',
    );
  }
  // The last line of a file often has no line break, and the one at the end of
  // old_string then stands for the end of the file.
  if (oldText.endsWith('\n') && !content.endsWith('\n')) {
    return _within(
      content.length,
      replaceText('$content\n', oldText, newText, replaceAll: replaceAll),
    );
  }
  final precise = _climb(content, oldText, newText, replaceAll, isLast: false);
  if (precise != null) return precise;

  // The file does not have the codes, so the new text must not bring them.
  final letters = withLetters(oldText);
  if (letters != oldText) {
    return _noted(
      replaceText(
        content,
        letters,
        withLetters(newText),
        replaceAll: replaceAll,
      ),
      r'Codes such as \u00e9 were taken for the letters they stand for, which '
      'the file has. Send the letters themselves.',
    );
  }

  // Line numbers copied from read_file. They are removed before the similar
  // matches are tried, which would otherwise write them into the file.
  final withoutNumbers = _withoutGutter(oldText, content);
  if (withoutNumbers != null) {
    final replacement = _gutter.hasMatch(newText)
        ? _withoutGutter(newText, content, atLeast: 1)
        : newText;
    if (replacement == null) {
      return const NotReplaced(
        'old_string contains the line numbers of read_file, but new_string '
        'only in part. Send both without the "N|" at the start of the lines.',
      );
    }
    return _noted(
      _climb(content, withoutNumbers, replacement, replaceAll, isLast: false) ??
          NotReplaced(notFound(content, withoutNumbers)),
      'The line numbers of read_file ("N|") were removed from old_string. '
      'Send the text without them.',
    );
  }

  // Before the similar matches: the new text resembles the old one, so they
  // would find it and change it a second time.
  if (newText.trim().length >= 8 && content.contains(newText)) {
    return const AlreadyReplaced();
  }
  // One line that only resembles the given one is another entry of a list,
  // and nothing around it says that it is the right one.
  final hasLinesAround =
      oldText.split('\n').where((line) => line.trim().isNotEmpty).length > 1;
  return (hasLinesAround
          ? _climb(content, oldText, newText, replaceAll, isLast: true)
          : null) ??
      NotReplaced(notFound(content, oldText));
}

/// [outcome] for a file of [length] characters, found in the same text with a line
/// break at its end.
ReplaceOutcome _within(int length, ReplaceOutcome outcome) => switch (outcome) {
  Replaced(:final edits, :final strategy, :final notes) => Replaced(
    [
      for (final edit in edits)
        edit.end <= length
            ? edit
            : TextEdit(
                edit.start,
                length,
                edit.text.endsWith('\n')
                    ? edit.text.substring(0, edit.text.length - 1)
                    : edit.text,
              ),
    ],
    strategy: strategy,
    notes: notes,
  ),
  _ => outcome,
};

ReplaceOutcome _noted(ReplaceOutcome outcome, String note) => switch (outcome) {
  Replaced(:final edits, :final strategy, :final notes) => Replaced(
    edits,
    strategy: strategy,
    notes: [...notes, note],
  ),
  _ => outcome,
};

ReplaceOutcome? _climb(
  String content,
  String oldText,
  String newText,
  bool replaceAll, {
  required bool isLast,
}) {
  for (final strategy in matchStrategies) {
    if (strategy.isApproximate != isLast) continue;
    final spans = [
      for (final (start, end) in strategy.find(content, oldText))
        if (!strategy.isApproximate ||
            isMeantBlock(content.substring(start, end), oldText, newText))
          (start, end),
    ];
    if (spans.isEmpty) continue;
    if (spans.length > 1 && (!replaceAll || strategy.isApproximate)) {
      return NotReplaced(
        '${strategy.isApproximate ? 'Similar text' : 'old_string'} occurs '
        '${spans.length} times. Add surrounding lines to make it unique'
        '${strategy.isApproximate ? '' : ', or set replace_all'}. Found at:\n'
        '${locations(content, spans)}',
      );
    }
    if (strategy.name == 'whitespace_collapsed' &&
        spans.any((span) => _hidesBlankLine(content, span, oldText))) {
      return const NotReplaced(
        'The matching text has blank lines that old_string leaves out. Read '
        'the block again and include them in old_string and new_string.',
      );
    }
    if (strategy.name != 'exact') {
      final problem = _escapeProblem(content, spans, oldText, newText);
      if (problem != null) return NotReplaced(problem);
    }
    return Replaced(
      [
        for (final (start, end) in spans)
          TextEdit(
            start,
            end,
            strategy.name == 'exact'
                ? newText
                : _fitted(content, start, end, oldText, newText, strategy),
          ),
      ],
      strategy: strategy.name,
      notes: [
        if (strategy.isApproximate)
          'old_string only resembled the text in the file. Check in the diff '
              'that the change is where you wanted it, and that no line next to '
              'it was doubled or lost.',
      ],
    );
  }
  return null;
}

/// Adapts the replacement to what the file has where the model was imprecise.
String _fitted(
  String content,
  int start,
  int end,
  String oldText,
  String newText,
  MatchStrategy strategy,
) {
  final region = content.substring(start, end);
  var text = newText;
  if (text.contains(r'\t') &&
      region.contains('\t') &&
      oldText.contains(r'\t')) {
    text = text.replaceAll(r'\t', '\t');
  }
  if (strategy.name == 'escape_normalized') {
    text = text.replaceAll(r'\n', '\n').replaceAll(r'\r', '');
  }
  if (strategy.name == 'unicode_normalized') {
    text = _keepPunctuation(region, oldText, text);
  }
  final lineStart = content.lastIndexOf('\n', start == 0 ? 0 : start - 1) + 1;
  final before = start == 0 ? '' : content.substring(lineStart, start);
  final startsMidLine = before.trim().isNotEmpty;
  if (!startsMidLine) text = _reindented(region, oldText, text);
  return strategy.isApproximate
      ? withLinesOfFile(region, oldText, newText, text)
      : text;
}

/// Moves [text] to the indentation of the file, keeping its inner structure.
String _reindented(String region, String oldText, String text) {
  final oldFirst = _firstLine(oldText);
  final fileFirst = _firstLine(region);
  if (oldFirst == null || fileFirst == null || text.isEmpty) return text;
  final oldIndent = _indentOf(oldFirst);
  final fileIndent = _indentOf(fileFirst);
  if (oldIndent == fileIndent) return text;
  return [
    for (final line in text.split('\n'))
      if (line.trim().isEmpty)
        line
      else if (_indentOf(line).startsWith(oldIndent))
        '$fileIndent${line.substring(oldIndent.length)}'
      else
        '$fileIndent${line.trimLeft()}',
  ].join('\n');
}

String? _firstLine(String text) =>
    text.split('\n').where((line) => line.trim().isNotEmpty).firstOrNull;

String _indentOf(String line) =>
    line.substring(0, line.length - line.trimLeft().length);

/// Keeps the quotes and dashes of the file at both ends of the replacement as
/// far as the old and the new text agree.
String _keepPunctuation(String region, String oldText, String newText) {
  final mapped = plainPunctuation(region);
  final old = plainPunctuation(oldText).text;
  if (mapped.text != old) return newText;
  final wanted = plainPunctuation(newText);
  final shorter = old.length < wanted.text.length
      ? old.length
      : wanted.text.length;
  var head = 0;
  while (head < shorter && old[head] == wanted.text[head]) {
    head++;
  }
  var tail = 0;
  while (tail < shorter - head &&
      old[old.length - 1 - tail] ==
          wanted.text[wanted.text.length - 1 - tail]) {
    tail++;
  }
  // Step back where a cut would go through a replaced character.
  while (head > 0 &&
      (mapped.original((0, head)) == null ||
          wanted.original((0, head)) == null)) {
    head--;
  }
  while (tail > 0 &&
      (mapped.original((old.length - tail, old.length)) == null ||
          wanted.original((wanted.text.length - tail, wanted.text.length)) ==
              null)) {
    tail--;
  }
  final headEnd = head == 0 ? 0 : mapped.original((0, head))!.$2;
  final newHead = head == 0 ? 0 : wanted.original((0, head))!.$2;
  final tailStart = tail == 0
      ? region.length
      : mapped.original((old.length - tail, old.length))!.$1;
  final newTail = tail == 0
      ? newText.length
      : wanted.original((wanted.text.length - tail, wanted.text.length))!.$1;
  return region.substring(0, headEnd) +
      newText.substring(newHead, newTail) +
      region.substring(tailStart);
}

/// Arguments that were escaped once too often would write stray backslashes.
String? _escapeProblem(
  String content,
  List<Span> spans,
  String oldText,
  String newText,
) {
  final region = [
    for (final (start, end) in spans) content.substring(start, end),
  ].join();
  for (final escaped in const [r"\'", r'\"']) {
    if (oldText.contains(escaped) &&
        newText.contains(escaped) &&
        !region.contains(escaped)) {
      return 'old_string and new_string contain $escaped, but the file has '
          '${escaped[1]} there. Send the quotes without a backslash.';
    }
  }
  final runs = _backslashes(oldText);
  final fileRuns = _backslashes(region);
  final isDoubled =
      fileRuns.isNotEmpty &&
      runs.length == fileRuns.length &&
      (fileRuns.length > 1 || fileRuns.first > 1) &&
      [for (var i = 0; i < runs.length; i++) runs[i] == 2 * fileRuns[i]]
          .every((isDouble) => isDouble) &&
      _backslashes(newText).join(',') != fileRuns.join(',');
  return isDoubled
      ? 'Every backslash in old_string is there twice compared with the file. '
            'Send both texts with exactly the backslashes of the file.'
      : null;
}

List<int> _backslashes(String text) => [
  for (final match in RegExp(r'\\+').allMatches(text)) match[0]!.length,
];

bool _hidesBlankLine(String content, Span span, String oldText) {
  final blank = RegExp(r'\n[^\S\n]*(?=\n)');
  Iterable<int> counts(String text) =>
      RegExp(r'\s+')
          .allMatches(text)
          .map((run) => blank.allMatches(run[0]!).length);
  final ours = counts(content.substring(span.$1, span.$2)).toList();
  final shown = counts(oldText).toList();
  for (var i = 0; i < ours.length && i < shown.length; i++) {
    if (ours[i] > shown[i]) return true;
  }
  return false;
}

final RegExp _gutter = RegExp(r'^[ \t]*\d+\|', multiLine: true);
final RegExp _gutterLine = RegExp(r'^[ \t]*(\d+)\|');

/// [text] without consecutive line numbers in front of every line, or null when
/// it has none, or when the file itself has such lines.
String? _withoutGutter(String text, String content, {int atLeast = 2}) {
  if (_gutter.hasMatch(content)) return null;
  final lines = <String>[];
  int? expected;
  var count = 0;
  for (final line in text.split('\n')) {
    final match = _gutterLine.firstMatch(line);
    if (match == null) {
      if (line.trim().isNotEmpty) return null;
      lines.add(line);
    } else {
      final number = int.tryParse(match[1]!);
      if (number == null || (expected != null && number != expected)) {
        return null;
      }
      expected = number;
      count++;
      lines.add(line.substring(match.end));
    }
    if (expected != null) expected++;
  }
  final result = lines.join('\n');
  return count >= atLeast && result.trim().isNotEmpty ? result : null;
}
