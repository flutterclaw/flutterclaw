import 'package:flutter/widgets.dart';

/// How wide [text] is in one line when a [Text] shows it in [style] here: with the
/// fonts for other scripts, and bold if the user has asked the system for that.
double widthOfText(
  BuildContext context,
  String text,
  TextStyle style, {
  TextScaler? textScaler,
}) {
  final shown = DefaultTextStyle.of(context).style.merge(style);
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: MediaQuery.boldTextOf(context)
          ? shown.copyWith(fontWeight: FontWeight.bold)
          : shown,
    ),
    locale: Localizations.maybeLocaleOf(context),
    textDirection: Directionality.of(context),
    textScaler: textScaler ?? MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}
