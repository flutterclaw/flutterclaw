import 'package:fc_core/fc_core.dart' show Phrases, revealed;

/// [text] of somebody else, [revealed] and short enough to be shown: what is
/// longer than [limit] loses its middle, with a note in the language of [say].
String visibleText(
  String text, {
  required int limit,
  Phrases say = const Phrases(),
}) {
  final trimmed = text.trim();
  final headRoom = limit * 2 ~/ 3;
  final tailRoom = limit - headRoom;
  final String head;
  final String tail;
  if (trimmed.length <= limit * 2) {
    final shown = revealed(trimmed, say: say);
    if (shown.length <= limit) return shown;
    head = tail = shown;
  } else {
    // A text can have a million characters, so only its ends are looked at.
    head = revealed(_first(trimmed, headRoom), say: say);
    tail = revealed(_last(trimmed, tailRoom), say: say);
  }
  // The beginning says what it is; the end is where a surprise would be.
  final gap = say('The middle of these {count} characters is not shown', {
    'count': trimmed.length,
  });
  return '${_first(head, headRoom)}\n⟨$gap⟩\n${_last(tail, tailRoom)}';
}

/// Neither of these cuts a character in two.
String _first(String text, int length) {
  if (text.length <= length) return text;
  final isInside = _isLowHalf(text.codeUnitAt(length));
  return text.substring(0, isInside ? length - 1 : length);
}

String _last(String text, int length) {
  if (text.length <= length) return text;
  final start = text.length - length;
  return text.substring(_isLowHalf(text.codeUnitAt(start)) ? start + 1 : start);
}

bool _isLowHalf(int unit) => unit & 0xFC00 == 0xDC00;
