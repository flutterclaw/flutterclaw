import 'dart:convert';
import 'dart:typed_data';

import 'replace_text.dart';

/// A text file as the edit functions see it: line breaks are LF and there is no
/// byte order mark. Edits are applied to the original, so everything outside
/// them stays as it was, byte by byte.
final class TextFile {
  TextFile._(this._original, this.text, this._hasMark);

  factory TextFile.of(String original) {
    final hasMark = original.startsWith('\ufeff');
    final body = hasMark ? original.substring(1) : original;
    return TextFile._(body, body.replaceAll('\r\n', '\n'), hasMark);
  }

  /// Null when [bytes] are not UTF-8 text.
  static TextFile? decode(List<int> bytes) {
    try {
      final text = utf8.decode(bytes);
      if (text.contains('\u0000')) return null;
      // The decoder drops the mark, which has to be written again.
      final hasMark =
          bytes.length > 2 &&
          bytes[0] == 0xef &&
          bytes[1] == 0xbb &&
          bytes[2] == 0xbf;
      return TextFile.of(hasMark ? '\ufeff$text' : text);
    } on FormatException {
      return null;
    }
  }

  final String _original;
  final bool _hasMark;

  /// The content with LF line breaks.
  final String text;

  bool get _hasCarriageReturns => _original.length != text.length;

  /// The file after [edits], which refer to [text], are in order and do not
  /// overlap. New lines get the kind of line break their neighbors have.
  TextFile apply(List<TextEdit> edits) {
    final out = StringBuffer(_hasMark ? '\ufeff' : '');
    if (!_hasCarriageReturns) {
      var position = 0;
      for (final edit in edits) {
        out
          ..write(text.substring(position, edit.start))
          ..write(edit.text);
        position = edit.end;
      }
      out.write(text.substring(position));
      return TextFile.of(out.toString());
    }

    // Offsets in [text] of the line breaks that are CR LF in the original.
    final pairs = <int>[];
    for (final (index, match) in '\r\n'.allMatches(_original).indexed) {
      pairs.add(match.start - index);
    }
    int toOriginal(int offset) => offset + _countBelow(pairs, offset);
    var position = 0;
    for (final edit in edits) {
      out.write(
        _original.substring(toOriginal(position), toOriginal(edit.start)),
      );
      out.write(
        _breaksWithPair(pairs, edit)
            ? edit.text.replaceAll('\n', '\r\n')
            : edit.text,
      );
      position = edit.end;
    }
    out.write(_original.substring(toOriginal(position)));
    return TextFile.of(out.toString());
  }

  bool _breaksWithPair(List<int> pairs, TextEdit edit) {
    // The first line break at or after the start decides, or the last one of
    // the file.
    var at = text.indexOf('\n', edit.start);
    if (at < 0) at = text.lastIndexOf('\n');
    return at >= 0 && pairs.contains(at);
  }

  static int _countBelow(List<int> sorted, int limit) {
    var low = 0;
    var high = sorted.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (sorted[middle] < limit) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }

  Uint8List encode() => utf8.encode('${_hasMark ? '\ufeff' : ''}$_original');
}
