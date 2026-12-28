import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../foundation/direction.dart';

/// Whether a field is for an address, a key, a number or an expression. These are
/// written from left to right in every language. [autocorrect] is off for them.
bool holdsCode({
  required bool secret,
  required bool autocorrect,
  required TextInputType? keyboardType,
}) =>
    secret ||
    !autocorrect ||
    keyboardType != null && _codes.contains(keyboardType.index);

final Set<int> _codes = {
  TextInputType.number.index,
  TextInputType.phone.index,
  TextInputType.datetime.index,
  TextInputType.emailAddress.index,
  TextInputType.url.index,
};

/// How the hint of a field that [holdsCode] runs: like what belongs there, unless
/// words of the app stand in it.
TextDirection directionOfCodeHint(String? hint, TextDirection around) =>
    labelDirectionOf(hint ?? '', around) == around && _hasLetter(hint ?? '')
    ? around
    : TextDirection.ltr;

bool _hasLetter(String text) =>
    textDirectionOf(text, TextDirection.ltr) ==
    textDirectionOf(text, TextDirection.rtl);

/// The edge at which the rows around a field begin, also for text that runs the
/// other way.
TextAlign startEdge(TextDirection around) =>
    around == TextDirection.ltr ? TextAlign.left : TextAlign.right;
