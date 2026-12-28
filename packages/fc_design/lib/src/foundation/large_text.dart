import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Whether letters are so large that what usually stands side by side has to
/// stand one below the other.
bool hasLargeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(10) > 15;

/// Whether letters are so large that one word may need the whole width of a phone,
/// with nothing beside it.
bool hasHugeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(10) > 25;

/// How many lines a text gets that is given [lines] in the usual size: large
/// letters need more room to say as much. Rows do that by themselves.
int linesFor(BuildContext context, int lines) =>
    (lines * math.max(1, MediaQuery.textScalerOf(context).scale(10) / 10))
        .round();

/// The size of a symbol next to text. It grows with the text, but not as much:
/// a symbol is recognized before a word can be read.
double symbolSize(BuildContext context, double size) =>
    MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.6).scale(size);
