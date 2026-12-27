import 'phrases.dart';

/// [text] of somebody else, so that a person sees everything that is in it before
/// allowing something.
///
/// Characters that hide, reorder or overwrite others are written out, as in
/// `⟨U+202E⟩`. Gaps that could push something out of sight are replaced by their
/// size, unless [keepsGaps], as code needs it.
///
/// [say] is the language of whoever reads it. What [Phrases.setOff] has closed
/// in stays closed in, without a trace.
String revealed(
  String text, {
  bool keepsGaps = false,
  Phrases say = const Phrases(),
}) {
  final written = say.isRightToLeft
      ? text.replaceAll('\r\n', '\n').split('\n').map(_writtenSetOff).join('\n')
      : _written(text);
  return keepsGaps ? written : _gaps(written, say);
}

/// One line that can have values closed in between U+2068 and U+2069. Those that
/// are not a pair were written out by [withoutTurns].
String _writtenSetOff(String line) =>
    withoutTurns(line).splitMapJoin(_closing, onNonMatch: _written);

final RegExp _closing = RegExp('[\u2068\u2069]');

String _written(String text) {
  final out = StringBuffer();
  final runes = text.runes.toList(growable: false);
  for (final (index, rune) in runes.indexed) {
    if (rune == 0x0A) {
      out.write('\n');
    } else if (rune == 0x0D) {
      // The end of a line in Windows. Alone it would overwrite one.
      if (index + 1 < runes.length && runes[index + 1] == 0x0A) continue;
      out.write('␍');
    } else if (rune == 0x09) {
      out.write('  ');
    } else if (rune < 0x20) {
      out.writeCharCode(0x2400 + rune);
    } else if (rune == 0x7F) {
      out.write('␡');
    } else if (_isJoiner(rune) && _joins(runes, index)) {
      out.writeCharCode(rune);
    } else if (_isHidden(rune)) {
      final code = rune.toRadixString(16).toUpperCase().padLeft(4, '0');
      out.write('⟨U+$code⟩');
    } else {
      out.writeCharCode(rune);
    }
  }
  return out.toString();
}

/// Characters without a shape of their own, and those that change the order or
/// the look of others.
bool _isHidden(int rune) {
  for (final (first, last) in _hidden) {
    if (rune < first) return false;
    if (rune <= last) return true;
  }
  return false;
}

const List<(int, int)> _hidden = [
  (0x80, 0x9F),
  (0xAD, 0xAD),
  (0x34F, 0x34F),
  (0x61C, 0x61C),
  (0x115F, 0x1160),
  (0x17B4, 0x17B5),
  (0x180B, 0x180F),
  (0x200B, 0x200F),
  (0x2028, 0x202E),
  (0x2060, 0x206F),
  (0x2800, 0x2800),
  (0x3164, 0x3164),
  (0xD800, 0xDFFF),
  (0xFE00, 0xFE0E),
  (0xFEFF, 0xFEFF),
  (0xFFA0, 0xFFA0),
  (0xFFF0, 0xFFFB),
  (0x1BCA0, 0x1BCA3),
  (0x1D173, 0x1D17A),
  (0xE0000, 0xE0FFF),
];

bool _isJoiner(int rune) => rune == 0x200C || rune == 0x200D;

/// Persian words, Indian scripts and families of emoji need joiners between
/// their letters. Commands do not.
bool _joins(List<int> runes, int index) =>
    index > 0 &&
    index + 1 < runes.length &&
    runes[index - 1] > 0x5FF &&
    runes[index + 1] > 0x5FF &&
    !_isHidden(runes[index - 1]) &&
    !_isHidden(runes[index + 1]);

final RegExp _emptyLines = RegExp(r'\n(?:[^\S\n]*\n){2,}');
final RegExp _spaces = RegExp(r'[^\S\n]{9,}');

String _gaps(String text, Phrases say) => text
    .replaceAllMapped(_emptyLines, (match) {
      final count = '\n'.allMatches(match[0]!).length - 1;
      return '\n⟨${say('{count} empty lines', {'count': count})}⟩\n';
    })
    .replaceAllMapped(
      _spaces,
      (match) => ' ⟨${say('{count} spaces', {'count': match[0]!.length})}⟩ ',
    );
