import 'package:flutter/widgets.dart';

/// The direction [text] is written in, by its first letter, as a browser does for
/// `dir="auto"`. [fallback] for text without letters.
TextDirection textDirectionOf(String text, TextDirection fallback) {
  for (final rune in text.runes) {
    if (_isRightToLeft(rune)) return TextDirection.rtl;
    if (_isLetter(rune)) return TextDirection.ltr;
  }
  return fallback;
}

/// The direction for a label, which may be a name, words of the app, or both in
/// one sentence: [around], unless not one letter of it is written that way.
TextDirection labelDirectionOf(String text, TextDirection around) {
  TextDirection? other;
  for (final rune in text.runes) {
    if (!_isRightToLeft(rune) && !_isLetter(rune)) continue;
    final direction = _isRightToLeft(rune)
        ? TextDirection.rtl
        : TextDirection.ltr;
    if (direction == around) return around;
    other = direction;
  }
  return other ?? around;
}

/// [text] for a place in the direction [around], with everything where it belongs.
///
/// A line with not one letter written that way keeps the order of its own words
/// and marks. Facts next to each other, such as `Telegram · 9:00`, each keep their
/// place: without that, a name and the number after it are one piece where two
/// directions meet.
String inOwnOrder(String text, TextDirection around) =>
    !_hasLetterOf(_opposite(around), text)
    ? text
    : text.split('\n').map((line) => _lineInOwnOrder(line, around)).join('\n');

String _lineInOwnOrder(String line, TextDirection around) {
  if (labelDirectionOf(line, around) != around) return _setOff(line, around);
  return line.contains(_dot)
      ? factsInOwnOrder(line.split(_dot), around).join(_dot)
      : line;
}

/// [facts] that will stand next to each other in the direction [around], for a
/// text that is put together from parts with different styles. See [inOwnOrder].
List<String> factsInOwnOrder(List<String> facts, TextDirection around) =>
    facts.any((fact) => _hasLetterOf(_opposite(around), fact))
    ? [for (final fact in facts) _setOff(fact, around)]
    : facts;

/// What stands between two facts.
const String _dot = ' · ';

/// Nothing outside of [text] changes its order, and it changes nothing outside.
String _setOff(String text, TextDirection around) =>
    '${labelDirectionOf(text, around) == TextDirection.rtl ? '\u2067' : '\u2066'}'
    '$text\u2069';

TextDirection _opposite(TextDirection direction) =>
    direction == TextDirection.ltr ? TextDirection.rtl : TextDirection.ltr;

bool _hasLetterOf(TextDirection direction, String text) => text.runes.any(
  (rune) => _isRightToLeft(rune)
      ? direction == TextDirection.rtl
      : direction == TextDirection.ltr && _isLetter(rune),
);

/// Tells a field the direction of what stands in it, which may be another one than
/// that of the app: somebody who writes Arabic in an app in English begins at the
/// right. Null for a field without letters, which follows what is around it.
class TypedDirection extends StatefulWidget {
  const TypedDirection({required this.text, required this.builder, super.key});

  final TextEditingController text;
  final Widget Function(BuildContext context, TextDirection? direction) builder;

  @override
  State<TypedDirection> createState() => _TypedDirectionState();
}

class _TypedDirectionState extends State<TypedDirection> {
  late TextDirection? _direction = _typed;

  TextDirection? get _typed {
    final text = widget.text.text;
    final direction = textDirectionOf(text, TextDirection.ltr);
    return direction == textDirectionOf(text, TextDirection.rtl)
        ? direction
        : null;
  }

  @override
  void initState() {
    super.initState();
    widget.text.addListener(_look);
  }

  @override
  void didUpdateWidget(TypedDirection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text == widget.text) return;
    oldWidget.text.removeListener(_look);
    widget.text.addListener(_look);
    _direction = _typed;
  }

  @override
  void dispose() {
    widget.text.removeListener(_look);
    super.dispose();
  }

  void _look() {
    final next = _typed;
    if (next != _direction) setState(() => _direction = next);
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _direction);
}

bool _isRightToLeft(int rune) =>
    // Hebrew, Arabic, Syriac, Thaana, N'Ko and their extensions.
    rune >= 0x0590 && rune <= 0x08FF ||
    rune >= 0xFB1D && rune <= 0xFDFF ||
    rune >= 0xFE70 && rune <= 0xFEFC ||
    rune >= 0x10800 && rune <= 0x10FFF ||
    rune >= 0x1E800 && rune <= 0x1EFFF;

bool _isLetter(int rune) =>
    rune >= 0x41 && rune <= 0x5A ||
    rune >= 0x61 && rune <= 0x7A ||
    rune >= 0xC0 && rune <= 0x2B8 && rune != 0xD7 && rune != 0xF7 ||
    rune >= 0x370 && rune <= 0x1FFF ||
    rune >= 0x2C00 && rune <= 0x2DFF ||
    rune >= 0x3040 && rune <= 0xD7FF ||
    rune >= 0xF900 && rune <= 0xFAFF ||
    rune >= 0x20000 && rune <= 0x3FFFF;

/// Text that somebody wrote in a language of their own: its words and marks are in
/// the order of that language, but it lines up with what is around it.
class NaturalText extends StatelessWidget {
  const NaturalText(
    this.text, {
    this.style,
    this.maxLines,
    this.textAlign,
    super.key,
  }) : _direction = textDirectionOf;

  /// For a place where names stand as well as words of the app. A sentence of
  /// the app keeps its order, whatever name it begins with.
  const NaturalText.label(
    this.text, {
    this.style,
    this.maxLines,
    this.textAlign,
    super.key,
  }) : _direction = labelDirectionOf;

  final String text;
  final TextStyle? style;
  final int? maxLines;

  /// In place of the edge at which lines around it start.
  final TextAlign? textAlign;

  final TextDirection Function(String text, TextDirection around) _direction;

  @override
  Widget build(BuildContext context) {
    final around = Directionality.of(context);
    final direction = _direction(text, around);
    return Text(
      inOwnOrder(text, direction),
      style: style,
      maxLines: maxLines,
      overflow: maxLines == null ? null : TextOverflow.ellipsis,
      textDirection: direction,
      textAlign:
          textAlign ??
          (around == TextDirection.ltr ? TextAlign.left : TextAlign.right),
    );
  }
}
