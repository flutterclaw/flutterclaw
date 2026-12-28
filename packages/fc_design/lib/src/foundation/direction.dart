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
    return Text(
      text,
      style: style,
      maxLines: maxLines,
      overflow: maxLines == null ? null : TextOverflow.ellipsis,
      textDirection: _direction(text, around),
      textAlign:
          textAlign ??
          (around == TextDirection.ltr ? TextAlign.left : TextAlign.right),
    );
  }
}
