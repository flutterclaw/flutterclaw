import 'package:flutter/widgets.dart';

import 'direction.dart';
import 'line_breaks.dart';
import 'names_in_order.dart';

/// [text] as it is shown in the direction [around]: its lines end where a reader
/// expects it, and its signs stand where they belong. The same object if it is
/// shown as it is.
String _shownAs(String text, TextDirection around, {double? size}) =>
    withWholeWords(
      around == TextDirection.rtl ? withNamesInOrder(text) : text,
      size: size,
    );

/// What is invisible gets the space between letters too, so all of them get a little
/// less.
double? _spacingOf(String text, String shown, double? spacing) =>
    spacing == null ? null : spacing * text.length / shown.length;

double? _sizeOf(
  BuildContext context,
  TextStyle style, [
  TextScaler? textScaler,
]) => switch (style.fontSize) {
  final size? => (textScaler ?? MediaQuery.textScalerOf(context)).scale(size),
  null => null,
};

/// Like [WholeWords], for a part of a text in the style [around].
TextSpan wholeWordsIn(
  BuildContext context,
  TextStyle around,
  String text, {
  TextStyle? style,
}) {
  final direction = Directionality.of(context);
  final whole = around.merge(style);
  final shown = _shownAs(
    inOwnOrder(text, direction),
    direction,
    size: _sizeOf(context, whole),
  );
  if (identical(shown, text)) return TextSpan(text: text, style: style);
  return TextSpan(
    text: shown,
    semanticsLabel: text,
    style: (style ?? const TextStyle()).copyWith(
      letterSpacing: _spacingOf(text, shown, whole.letterSpacing),
    ),
  );
}

/// A [Text] with whole words at the ends of its lines, see [withWholeWords]. All
/// text of the app is shown by it, so that this is true in every language.
///
/// Screen readers and what somebody selects get [text] as it is.
class WholeWords extends StatelessWidget {
  const WholeWords(
    this.text, {
    this.style,
    this.maxLines,
    this.textAlign,
    this.textDirection,
    this.textWidthBasis,
    this.textScaler,
    this.strutStyle,
    this.semanticsLabel,
    super.key,
  }) : _ordered = text;

  /// [ordered] is [text] with marks that keep its order, see [inOwnOrder].
  const WholeWords.ordered(
    this.text, {
    required this._ordered,
    this.style,
    this.maxLines,
    this.textAlign,
    this.textDirection,
    super.key,
  }) : textWidthBasis = null,
       textScaler = null,
       strutStyle = null,
       semanticsLabel = null;

  final String text;
  final String _ordered;
  final TextStyle? style;

  /// What does not fit into them ends with an ellipsis.
  final int? maxLines;

  final TextAlign? textAlign;
  final TextDirection? textDirection;
  final TextWidthBasis? textWidthBasis;

  /// In place of the one for the whole app.
  final TextScaler? textScaler;

  /// Puts its lines where text in another style next to it has them.
  final StrutStyle? strutStyle;

  /// What a screen reader says in place of [text].
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final direction = textDirection ?? Directionality.of(context);
    final overflow = maxLines == null ? null : TextOverflow.ellipsis;
    final isPlain =
        SelectionContainer.maybeOf(context) != null ||
        identical(_ordered, text) &&
            direction == TextDirection.ltr &&
            !needsWholeWords(text);
    if (isPlain) return _asItIs(overflow);
    final whole = DefaultTextStyle.of(context).style.merge(style);
    final shown = _shownAs(
      _ordered,
      direction,
      size: _sizeOf(context, whole, textScaler),
    );
    if (identical(shown, text)) return _asItIs(overflow);
    // The words without joiners stay with the ones that are shown: screen readers
    // say them, and tests find them.
    return Text.rich(
      TextSpan(text: shown, semanticsLabel: semanticsLabel ?? text),
      style: whole.copyWith(
        letterSpacing: _spacingOf(text, shown, whole.letterSpacing),
      ),
      maxLines: maxLines,
      overflow: overflow,
      textAlign: textAlign,
      textDirection: textDirection,
      textWidthBasis: textWidthBasis,
      textScaler: textScaler,
      strutStyle: strutStyle,
    );
  }

  Widget _asItIs(TextOverflow? overflow) => Text(
    text,
    style: style,
    maxLines: maxLines,
    overflow: overflow,
    textAlign: textAlign,
    textDirection: textDirection,
    textWidthBasis: textWidthBasis,
    textScaler: textScaler,
    strutStyle: strutStyle,
    semanticsLabel: semanticsLabel,
  );
}
