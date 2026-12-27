import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../app/strings.dart';
import '../../controls/action.dart';
import '../../controls/haptics.dart';
import '../../controls/overlays/dialogs.dart';
import '../../controls/overlays/notice.dart';
import '../../foundation/icons.dart';
import '../strings.dart';
import 'scope.dart';

/// Tap and long press on a link inside of a paragraph.
///
/// It is a tap recognizer to the paragraph, which therefore tells screen readers
/// that there is a link.
final class LinkRecognizer extends TapGestureRecognizer {
  LinkRecognizer({
    required GestureTapCallback onOpen,
    required GestureLongPressCallback onMenu,
  }) : _hold = LongPressGestureRecognizer()..onLongPress = onMenu {
    onTap = onOpen;
  }

  final LongPressGestureRecognizer _hold;

  @override
  void addPointer(PointerDownEvent event) {
    super.addPointer(event);
    _hold.addPointer(event);
  }

  @override
  void dispose() {
    _hold.dispose();
    super.dispose();
  }
}

void openLink(BuildContext context, Uri address) =>
    MarkdownScope.read(context)?.onLink?.call(address);

/// The menu behind a long press on a link.
Future<void> showLinkMenu(BuildContext context, Uri address) async {
  final scope = MarkdownScope.read(context);
  final words = context.chatStrings;
  final copied = context.strings.copied;
  FcHaptics.lifted();
  await showFcActions<void>(
    context,
    title: linkLabel(address),
    actions: [
      if (scope?.onLink != null)
        FcAction(
          label: words.openLink,
          icon: FcIcon.link,
          onSelected: () => scope!.onLink!(address),
        ),
      FcAction(
        label: words.copyLink,
        icon: FcIcon.copy,
        onSelected: () {
          unawaited(Clipboard.setData(ClipboardData(text: '$address')));
          if (context.mounted) showFcNotice(context, copied);
        },
      ),
      ...?scope?.linkActions?.call(address),
    ],
  );
}

/// An address as a person would write it.
String linkLabel(Uri address) {
  final text = address.toString();
  final short = text
      .replaceFirst(RegExp('^(?:https?://(?:www\\.)?|mailto:)'), '')
      .replaceFirst(RegExp(r'/$'), '');
  try {
    return Uri.decodeFull(short);
  } on ArgumentError {
    return short;
  }
}
