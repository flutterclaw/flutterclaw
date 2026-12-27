import 'package:flutter/widgets.dart';

import '../../foundation/icons.dart';
import '../announce.dart';
import 'notice_center.dart';

/// Shows one line at the bottom that goes away by itself, above the keyboard, the
/// bars and every [FcNoticeInset]. With an [action] it stays longer. A second
/// notice takes the place of the first.
///
/// For news that need no answer. An error that needs action belongs where it
/// happened.
void showFcNotice(
  BuildContext context,
  String text, {
  FcIcon? icon,
  String? action,
  VoidCallback? onAction,
}) {
  assert((action == null) == (onAction == null), 'An action needs both');
  announceOnApple(context, action == null ? text : '$text, $action');
  NoticeCenter.of(context).show(
    context,
    Notice(text: text, icon: icon, action: action, onAction: onAction),
  );
}

/// Marks something that stands at the bottom of the screen, such as a bar or a
/// composer. Notices appear above it.
///
/// What the padding of the page already covers needs none.
class FcNoticeInset extends StatefulWidget {
  const FcNoticeInset({required this.child, super.key});

  final Widget child;

  @override
  State<FcNoticeInset> createState() => _FcNoticeInsetState();
}

class _FcNoticeInsetState extends State<FcNoticeInset> {
  NoticeCenter? _center;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Below another page, or in a hidden tab, it stands in nobody's way.
    final shown =
        TickerMode.valuesOf(context).enabled && Visibility.of(context);
    final center = shown ? NoticeCenter.of(context) : null;
    if (center == _center) return;
    _center?.insets.remove(context);
    (_center = center)?.insets.add(context);
  }

  @override
  void dispose() {
    _center?.insets.remove(context);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
