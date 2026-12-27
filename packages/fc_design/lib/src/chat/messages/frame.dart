import 'package:flutter/widgets.dart';

import '../../app/strings.dart';
import '../../controls/action.dart';
import '../../controls/button.dart';
import '../../controls/overlays/menu.dart';
import '../../foundation/icons.dart';
import '../../foundation/theme.dart';
import '../../material/soft_size.dart';
import '../quiet.dart';
import '../strings.dart';
import '../transcript/transcript.dart';

/// What every message has around it: a menu on a long press, and below it the
/// time and the same actions as buttons, always or after a tap.
class MessageFrame extends StatefulWidget {
  const MessageFrame({
    required this.child,
    required this.actions,
    this.time,
    this.alwaysOpen = false,
    this.atEnd = false,
    this.radius,
    this.menu = true,
    this.below,
    super.key,
  });

  final Widget child;

  /// The buttons are those with a symbol from section 0; the menu has them all.
  final List<FcAction> actions;

  /// When it was written.
  final String? time;

  /// Shows the buttons without a tap: for the last reply.
  final bool alwaysOpen;

  /// For messages of the user.
  final bool atEnd;

  /// Of the child, when it is lifted by the menu.
  final double? radius;

  /// Off while a long press selects text.
  final bool menu;

  /// Stands between the message and the buttons.
  final Widget? below;

  @override
  State<MessageFrame> createState() => _MessageFrameState();
}

class _MessageFrameState extends State<MessageFrame> {
  var _open = false;

  void _toggle() {
    FcTranscript.keepStill(context);
    setState(() => _open = !_open);
  }

  @override
  Widget build(BuildContext context) {
    final hasMore = widget.actions.isNotEmpty || widget.time != null;
    final tappable = hasMore && !widget.alwaysOpen && widget.menu;
    final open = hasMore && (widget.alwaysOpen || _open);
    final side = widget.atEnd
        ? CrossAxisAlignment.end
        : CrossAxisAlignment.stretch;
    return Column(
      crossAxisAlignment: side,
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onTap: tappable ? _toggle : null,
          excludeFromSemantics: true,
          child: FcContextMenu(
            actions: widget.menu ? widget.actions : const [],
            radius: widget.radius,
            child: widget.child,
          ),
        ),
        ?widget.below,
        if (hasMore)
          SoftSize(
            alignment: widget.atEnd
                ? AlignmentDirectional.topEnd
                : AlignmentDirectional.topStart,
            child: open
                ? _Tools(widget)
                : _ActionsForReaders(actions: widget.actions),
          ),
      ],
    );
  }
}

/// The equivalent of the long press for screen readers. It has no room of its
/// own that anybody would see.
class _ActionsForReaders extends StatelessWidget {
  const _ActionsForReaders({required this.actions});

  final List<FcAction> actions;

  @override
  Widget build(BuildContext context) => actions.isEmpty
      ? const SizedBox.shrink()
      : FcMenu(
          actions: actions,
          builder: (context, open) => Semantics(
            container: true,
            button: true,
            label: context.chatStrings.messageActions,
            onTap: open,
            child: const SizedBox(width: 44, height: 4),
          ),
        );
}

class _Tools extends StatelessWidget {
  const _Tools(this.frame);

  final MessageFrame frame;

  /// More than this go into a menu.
  static const _most = 4;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final tint = quietTint(fc.colors);
    final direct = [
      for (final action in frame.actions)
        if (action.section == 0 &&
            action.icon != null &&
            action.children.isEmpty &&
            action.enabled)
          action,
    ];
    final shown =
        direct.length == frame.actions.length && direct.length <= _most
        ? direct
        : direct.take(_most - 1).toList();
    final rest = [
      for (final action in frame.actions)
        if (!shown.contains(action)) action,
    ];
    final time = frame.time == null
        ? null
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              frame.time!,
              style: fc.type.footnote.copyWith(color: fc.colors.textSecondary),
            ),
          );
    // The symbols line up with the text, their targets reach beyond it.
    final outset = shown.isEmpty && rest.isEmpty
        ? 0.0
        : fc.isApple
        ? -13.0
        : -14.0;
    final forward = Directionality.of(context) == TextDirection.ltr;
    return Transform.translate(
      offset: Offset(outset * (forward ? 1 : -1) * (frame.atEnd ? -1 : 1), 0),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (frame.atEnd) ?time,
          for (final action in shown)
            FcIconButton(
              icon: action.icon!,
              label: action.label,
              size: FcButtonSize.small,
              selected: action.selected,
              tint: tint,
              onPressed: action.onSelected,
            ),
          if (rest.isNotEmpty)
            FcIconButton(
              icon: FcIcon.more,
              label: context.strings.more,
              size: FcButtonSize.small,
              tint: tint,
              onPressed: null,
              menu: rest,
            ),
          if (!frame.atEnd) ?time,
        ],
      ),
    );
  }
}
