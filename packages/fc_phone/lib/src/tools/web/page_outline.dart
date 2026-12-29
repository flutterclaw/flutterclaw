import 'dart:math';

/// A page as lines of text, and how a model gets to see it.
final class PageOutline {
  PageOutline(
    String text, {
    this.goesOn = false,
    this.seeMore = 'browser_snapshot',
  }) : lines = List.unmodifiable(
         text.isEmpty ? const <String>[] : text.trimRight().split('\n'),
       );

  final List<String> lines;

  /// The page has more than these lines.
  final bool goesOn;

  /// The call that shows the rest.
  final String seeMore;

  /// About three thousand tokens.
  static const int maxChars = 12000;

  /// The lines from [offset] on that fit, and how to see the others.
  ///
  /// [more] are the other arguments the model needs for the rest, such as
  /// `ref e5 and `.
  String part({int offset = 0, String more = ''}) {
    if (lines.isEmpty) return '(The page shows nothing.)';
    if (offset >= lines.length) {
      return '(There are only ${lines.length} lines.)';
    }
    final (:text, :end) = _fitting(lines, offset);
    if (end == lines.length && !goesOn) return text;
    final left = goesOn ? 'More' : '${lines.length - end} more';
    return '$text\n… $left lines: $seeMore with ${more}offset $end';
  }

  static ({String text, int end}) _fitting(List<String> lines, int from) {
    final out = StringBuffer();
    var at = from;
    while (at < lines.length &&
        (at == from || out.length + lines[at].length < maxChars)) {
      if (at > from) out.write('\n');
      out.write(lines[at++]);
    }
    return (text: '$out', end: at);
  }

  /// What is different from [before], or null when showing the page again takes
  /// less. Empty when nothing is.
  String? changesSince(PageOutline before) {
    final hunks = _differences(before.lines, lines);
    if (hunks == null) return null;
    if (hunks.isEmpty) return '';
    final out = <String>[];
    var shownParent = -1;
    for (final (:removed, :added, :at) in hunks) {
      for (final line in removed) {
        // Something that comes back changed is not gone.
        final ref = _refOf(line);
        if (ref != null && lines.any((other) => _refOf(other) == ref)) continue;
        out.add('- ${_short(line.trim())}');
      }
      final parent = _parentOf(at);
      if (parent >= 0 && parent != shownParent && added.isNotEmpty) {
        out.add('  ${_short(lines[parent])}');
        shownParent = parent;
      }
      out.addAll([for (final line in added) '+ $line']);
    }
    final whole = _fitting(lines, 0).text.length;
    final (:text, :end) = _fitting(out, 0);
    if (text.length > whole * 0.6) return null;
    return end == out.length ? text : '$text\n… and more changes: see $seeMore';
  }

  /// The line [at] stands in, by its indentation, or -1.
  int _parentOf(int at) {
    if (at >= lines.length) return -1;
    final indent = _indentOf(lines[at]);
    for (var i = at - 1; i >= 0; i--) {
      if (_indentOf(lines[i]) < indent) return i;
    }
    return -1;
  }

  static int _indentOf(String line) => line.length - line.trimLeft().length;

  static final RegExp _ref = RegExp(r'^\s*(?:[^"\[]*: )?\[(e?\d+)\]');

  static String? _refOf(String line) => _ref.firstMatch(line)?[1];

  static String _short(String line) =>
      line.length <= 120 ? line : '${line.substring(0, 119)}…';

  static List<({List<String> removed, List<String> added, int at})>?
  _differences(List<String> a, List<String> b) {
    var start = 0;
    while (start < a.length && start < b.length && a[start] == b[start]) {
      start++;
    }
    var endA = a.length;
    var endB = b.length;
    while (endA > start && endB > start && a[endA - 1] == b[endB - 1]) {
      endA--;
      endB--;
    }
    final n = endA - start;
    final m = endB - start;
    if (n == 0 && m == 0) return const [];
    // Another page rather than a change.
    if (n * m > 2000000) return null;
    // Longest common subsequence from the back.
    final width = m + 1;
    final common = List.filled((n + 1) * width, 0);
    for (var i = n - 1; i >= 0; i--) {
      for (var j = m - 1; j >= 0; j--) {
        common[i * width + j] = a[start + i] == b[start + j]
            ? common[(i + 1) * width + j + 1] + 1
            : max(common[(i + 1) * width + j], common[i * width + j + 1]);
      }
    }
    final hunks = <({List<String> removed, List<String> added, int at})>[];
    var i = 0;
    var j = 0;
    while (i < n || j < m) {
      if (i < n && j < m && a[start + i] == b[start + j]) {
        i++;
        j++;
        continue;
      }
      final removed = <String>[];
      final added = <String>[];
      final at = start + j;
      while ((i < n || j < m) &&
          !(i < n && j < m && a[start + i] == b[start + j])) {
        if (j >= m ||
            (i < n &&
                common[(i + 1) * width + j] >= common[i * width + j + 1])) {
          removed.add(a[start + i++]);
        } else {
          added.add(b[start + j++]);
        }
      }
      hunks.add((removed: removed, added: added, at: at));
    }
    return hunks;
  }
}
