import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

import '../foundation/theme.dart';

/// Reads [text] to users of VoiceOver. Android has live regions for this and
/// deprecates announcements, so there it does nothing.
void announceOnApple(BuildContext context, String text) =>
    announcerOnApple(context)(text);

/// The same for later, when [context] may be gone.
void Function(String text) announcerOnApple(BuildContext context) {
  if (!context.fc.isApple || !MediaQuery.supportsAnnounceOf(context)) {
    return (_) {};
  }
  final view = View.of(context);
  final direction = Directionality.of(context);
  return (text) => SemanticsService.sendAnnouncement(view, text, direction);
}
