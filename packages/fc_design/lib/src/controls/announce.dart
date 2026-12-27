import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

import '../foundation/theme.dart';

/// Reads [text] to users of VoiceOver. Android has live regions for this and
/// deprecates announcements, so there it does nothing.
void announceOnApple(BuildContext context, String text) {
  if (!context.fc.isApple || !MediaQuery.supportsAnnounceOf(context)) return;
  SemanticsService.sendAnnouncement(
    View.of(context),
    text,
    Directionality.of(context),
  );
}
