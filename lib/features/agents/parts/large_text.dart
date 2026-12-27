import 'package:flutter/widgets.dart';

/// Whether letters are so large that what usually stands side by side has to
/// stand one below the other.
bool hasLargeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(10) > 15;

/// How many lines a text gets that is given [lines] in the usual size. Large
/// letters need more room to say as much.
int linesFor(BuildContext context, int lines) =>
    hasLargeText(context) ? lines * 2 : lines;
