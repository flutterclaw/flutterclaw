import 'dart:math' as math;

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

/// [style] so much smaller that [text] in one line fits into [room], but not smaller
/// than it is without the setting for large text.
TextStyle styleToFit(
  BuildContext context,
  String text,
  TextStyle style,
  double room,
) {
  final least = 10 / MediaQuery.textScalerOf(context).scale(10);
  var shown = style;
  var share = 1.0;
  // Android makes small letters grow more than large ones: once may not be enough.
  for (var tries = 0; tries < 4 && share > least; tries++) {
    final width = widthOfText(context, text, shown);
    if (width <= room) break;
    share = math.max(least, share * (room - 1) / width);
    shown = style.copyWith(
      fontSize: style.fontSize! * share,
      letterSpacing: (style.letterSpacing ?? 0) * share,
    );
  }
  return shown;
}

/// [styleToFit] for the word of [text] that takes the most room, such as an
/// address, which should not end one line and begin the next. Words in Chinese,
/// Japanese and Thai may.
TextStyle styleToFitWords(
  BuildContext context,
  String text,
  TextStyle style,
  double room,
) => _words
    .allMatches(text)
    .map((word) => styleToFit(context, word[0]!, style, room))
    .fold(
      style,
      (least, next) => next.fontSize! < least.fontSize! ? next : least,
    );

final RegExp _words = RegExp(
  r'[^\s\u0E00-\u0EFF\u1000-\u109F\u1780-\u17FF\u2E80-\uABFF\uF900-\uFFFF]+',
);
