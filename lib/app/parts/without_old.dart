import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../words/words.dart';

/// Asks whether the agents of this phone may start without the data of version
/// 1, after a `PhoneBroken.canStartWithoutOld`.
Future<bool> confirmWithoutOld(BuildContext context) {
  final words = context.words;
  return showFcConfirm(
    context,
    title: words.phoneWithoutOldTitle,
    message: words.phoneWithoutOldText,
    confirm: words.phoneWithoutOldGo,
  );
}
