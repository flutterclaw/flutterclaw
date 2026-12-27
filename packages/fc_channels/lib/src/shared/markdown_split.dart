import 'split.dart';

/// Splits Markdown into messages of at most [limit] UTF-16 code units.
///
/// A cut falls on a paragraph, line or word boundary when there is one, never
/// inside a character, and a code block that spans a cut is closed in one
/// part and opened again in the next, so every part renders on its own. Parts
/// that would be blank are left out, so the result can be empty.
List<String> splitMarkdown(String text, int limit) {
  assert(limit >= 64, 'Too small to hold a code fence and some text');
  final parts = <String>[];
  _Fence? open;
  var start = 0;
  var atLineStart = true;
  while (start < text.length) {
    final prefix = open == null ? '' : '${open.opening}\n';
    if (prefix.length + text.length - start <= limit) {
      _add(parts, '$prefix${text.substring(start)}');
      break;
    }
    var room = limit - prefix.length;
    var cut = _cut(text, start, room);
    var after = _scan(text.substring(start, cut.end), open, atLineStart);
    var closing = after.fence == null ? '' : '\n${after.fence!.marker}';
    if (cut.end - start + closing.length > room) {
      room -= closing.length;
      cut = _cut(text, start, room);
      after = _scan(text.substring(start, cut.end), open, atLineStart);
      closing = after.fence == null ? '' : '\n${after.fence!.marker}';
    }
    var end = cut.end;
    var next = cut.next;
    var fence = after.fence;
    final opened = after.openedAt;
    if (fence != null && opened != null && opened > 0) {
      // Only the opening line of a block would be left at the end.
      if (start + opened + fence.opening.length >= end) {
        end = start + opened - 1;
        next = start + opened;
        fence = null;
        closing = '';
      }
    }
    var body = text.substring(start, end);
    if (closing.isNotEmpty) body = _trimNewlines(body);
    _add(parts, '$prefix$body$closing');
    atLineStart = next > 0 && text.codeUnitAt(next - 1) == 0x0a;
    if (fence != null && atLineStart) {
      // The block ends right after the cut: do not open an empty one.
      final line = _lineAt(text, next);
      if (fence.isClosedBy(line)) {
        next += line.length;
        if (next < text.length) next++;
        fence = null;
      }
    }
    if (fence == null) {
      while (next < text.length && text.codeUnitAt(next) == 0x0a) {
        next++;
        atLineStart = true;
      }
    }
    open = fence;
    start = next;
  }
  return parts;
}

void _add(List<String> parts, String part) {
  if (part.trim().isNotEmpty) parts.add(part);
}

String _trimNewlines(String text) {
  var end = text.length;
  while (end > 0 && text.codeUnitAt(end - 1) == 0x0a) {
    end--;
  }
  return text.substring(0, end);
}

String _lineAt(String text, int start) {
  final end = text.indexOf('\n', start);
  return text.substring(start, end < 0 ? text.length : end);
}

/// Where a part ends and where the next one begins.
({int end, int next}) _cut(String text, int start, int room) {
  final limit = start + room;
  for (final (separator, atLeast) in const [('\n\n', 2), ('\n', 4), (' ', 2)]) {
    final at = text.lastIndexOf(separator, limit);
    if (at > start + room ~/ atLeast) {
      return (end: at, next: at + separator.length);
    }
  }
  final end = characterBoundary(text, start, limit);
  return (end: end, next: end);
}

final _fenceLine = RegExp(r'^ {0,3}(`{3,}|~{3,})([^]*)$');

/// Longer ones are not repeated in every part: they would leave no room.
const _longestMarker = 8;

final class _Fence {
  const _Fence(this.marker, this.info);

  final String marker;
  final String info;

  /// A very long info string would leave no room for the code.
  String get opening => info.length > 32 ? marker : '$marker$info';

  bool isClosedBy(String line) {
    final match = _fenceLine.firstMatch(line);
    return match != null &&
        match[1]!.startsWith(marker) &&
        match[2]!.trim().isEmpty;
  }
}

/// The block that is open after [segment], and where it was opened if that
/// happened inside the segment.
({_Fence? fence, int? openedAt}) _scan(
  String segment,
  _Fence? open,
  bool atLineStart,
) {
  var fence = open;
  int? openedAt;
  var offset = 0;
  for (final line in segment.split('\n')) {
    if (offset > 0 || atLineStart) {
      if (fence == null) {
        final match = _fenceLine.firstMatch(line);
        if (match != null &&
            match[1]!.length <= _longestMarker &&
            !(match[1]!.startsWith('`') && match[2]!.contains('`'))) {
          fence = _Fence(match[1]!, match[2]!.trimRight());
          openedAt = offset;
        }
      } else if (fence.isClosedBy(line)) {
        fence = null;
        openedAt = null;
      }
    }
    offset += line.length + 1;
  }
  return (fence: fence, openedAt: openedAt);
}
