import 'package:flutter/widgets.dart';

import '../../foundation/icons.dart';
import '../announce.dart';
import 'notice_center.dart';
import 'overlay.dart';

/// Shows one line at the bottom that goes away by itself, above the keyboard, the
/// bars and every [FcNoticeInset]. With an [action] it stays longer. A second
/// notice takes the place of the first.
///
/// [onGone] is called when it is no longer there, whether by itself, because of
/// another one or after [onAction].
///
/// For news that need no answer. An error that needs action belongs where it
/// happened.
void showFcNotice(
  BuildContext context,
  String text, {
  FcIcon? icon,
  String? action,
  VoidCallback? onAction,
  VoidCallback? onGone,
}) => FcNotices.of(context)
    .show(text, icon: icon, action: action, onAction: onAction, onGone: onGone);

/// Shows notices like [showFcNotice], also after the page that made it is gone.
final class FcNotices {
  FcNotices.of(this._context)
    : _center = NoticeCenter.of(_context),
      _announce = announcerOnApple(_context) {
    _surroundings = _center.surroundingsOf(_context);
  }

  final BuildContext _context;
  final NoticeCenter _center;
  final void Function(String text) _announce;
  late final Surroundings _surroundings;

  void show(
    String text, {
    FcIcon? icon,
    String? action,
    VoidCallback? onAction,
    VoidCallback? onGone,
  }) {
    assert((action == null) == (onAction == null), 'An action needs both');
    _announce(action == null ? text : '$text, $action');
    _center.show(
      _context,
      _surroundings,
      Notice(
        text: text,
        icon: icon,
        action: action,
        onAction: onAction,
        onGone: onGone,
      ),
    );
  }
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
