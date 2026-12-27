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
import 'address.dart';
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

/// Follows a link whose words are [text]. When they name another place than
/// [address], the user sees first where it really leads.
Future<void> openLink(BuildContext context, Uri address, String text) async {
  final onLink = MarkdownScope.read(context)?.onLink;
  if (onLink == null) return;
  if (leadsElsewhere(text, address)) {
    final words = context.chatStrings;
    final isAgreed = await showFcConfirm(
      context,
      title: words.linkLeadsTo(placeOf(address)),
      message: wholeAddress(address),
      confirm: words.openLink,
    );
    if (!isAgreed) return;
  }
  onLink(address);
}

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
    ],
  );
}
