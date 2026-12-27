import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../app/strings.dart';
import '../../controls/action.dart';
import '../../controls/haptics.dart';
import '../../foundation/icons.dart';

/// The entry of a menu that copies a message.
FcAction copyAction(BuildContext context, String Function() text) => FcAction(
  label: context.strings.copy,
  icon: FcIcon.copy,
  onSelected: () {
    unawaited(Clipboard.setData(ClipboardData(text: text())));
    FcHaptics.selection();
  },
);
