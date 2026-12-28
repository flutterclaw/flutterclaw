import 'dart:math' as math;

import 'package:flutter/rendering.dart' show OverflowBoxFit;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../app/strings.dart';
import '../../controls/action.dart';
import '../../controls/button.dart';
import '../../controls/focus_mark.dart';
import '../../controls/one_line.dart';
import '../../controls/overlays/menu.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../../material/soft_size.dart';
import '../quiet.dart';
import '../strings.dart';
import '../transcript/transcript.dart';
import 'tool_reach.dart';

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

  /// Without a finger the buttons open with the keys of a menu.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    final opens =
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.contextMenu;
    if (!node.hasPrimaryFocus || !opens) return KeyEventResult.ignored;
    if (event is KeyDownEvent) _toggle();
    return KeyEventResult.handled;
  }

  void _toggle() {
    FcTranscript.keepStill(context);
    setState(() => _open = !_open);
  }

  @override
  Widget build(BuildContext context) {
    final hasMore = widget.actions.isNotEmpty || widget.time != null;
    final tappable = hasMore && !widget.alwaysOpen && widget.menu;
    final open = hasMore && (widget.alwaysOpen || _open);
    // A long press is hard to find without sight, so there is a button for it.
    final byReader = MediaQuery.accessibleNavigationOf(context);
    final side = widget.atEnd
        ? CrossAxisAlignment.end
        : CrossAxisAlignment.stretch;
    final content = Column(
      crossAxisAlignment: side,
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onTap: tappable ? _toggle : null,
          excludeFromSemantics: true,
          child: FocusMark(
            isWhole: true,
            shape: context.fc.shape.rounded(widget.radius ?? FcSpace.x2),
            child: Focus(
              canRequestFocus: tappable,
              skipTraversal: !tappable,
              includeSemantics: false,
              onKeyEvent: _onKey,
              child: _Focused(
                radius: widget.radius,
                child: FcContextMenu(
                  actions: widget.menu ? widget.actions : const [],
                  radius: widget.radius,
                  child: widget.child,
                ),
              ),
            ),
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
                : byReader && widget.actions.isNotEmpty
                ? _Tools(widget, folded: true)
                : const SizedBox.shrink(),
          ),
      ],
    );
    if (!hasMore) return content;
    return ToolReach(
      // The rest is in the smallest gap between two messages.
      above: context.fc.target - _Tools._height - FcSpace.x2,
      child: content,
    );
  }
}

/// A ring around the message that the keyboard has reached, on iOS. What is inside stays
/// the same widget, or it would forget what it shows.
class _Focused extends StatelessWidget {
  const _Focused({required this.radius, required this.child});

  final double? radius;
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    position: DecorationPosition.foreground,
    decoration: Focus.of(context).hasPrimaryFocus && context.fc.isApple
        ? ShapeDecoration(
            shape: context.fc.shape.rounded(
              radius ?? FcSpace.x2,
              side: BorderSide(
                color: context.colors.accent,
                width: 3,
                strokeAlign: BorderSide.strokeAlignOutside,
              ),
            ),
          )
        : const ShapeDecoration(shape: RoundedRectangleBorder()),
    child: child,
  );
}

class _Tools extends StatelessWidget {
  const _Tools(this.frame, {this.folded = false});

  final MessageFrame frame;

  /// Only one button, whose menu has everything.
  final bool folded;

  /// More than this go into a menu.
  static const _most = 4;

  /// Of the line. The buttons are higher than this for a finger.
  static const double _height = 32;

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
    final shown = folded
        ? const <FcAction>[]
        : direct.length == frame.actions.length && direct.length <= _most
        ? direct
        : direct.take(_most - 1).toList();
    final rest = [
      for (final action in frame.actions)
        if (!shown.contains(action)) action,
    ];
    final time = frame.time == null
        ? null
        : Flexible(
            child: IgnorePointer(
              child: FcOneLine(
                frame.time!,
                style: fc.type.footnote.copyWith(
                  color: fc.colors.textSecondary,
                ),
              ),
            ),
          );
    // The symbols line up with the text, and their targets reach beyond it, into
    // the margin and the gap below. `EdgeReach` takes a finger there to them.
    final outset = shown.isEmpty && rest.isEmpty
        ? 0.0
        : fc.isApple
        ? -13.0
        : -14.0;
    final forward = Directionality.of(context) == TextDirection.ltr;
    final height = math.max(
      symbolSize(context, _height),
      MediaQuery.textScalerOf(context).scale(fc.type.footnote.fontSize! * 1.4),
    );
    final row = Transform.translate(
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
              label: folded
                  ? context.chatStrings.messageActions
                  : context.strings.more,
              size: FcButtonSize.small,
              tint: tint,
              onPressed: null,
              menu: rest,
            ),
          if (!frame.atEnd) ?time,
        ],
      ),
    );
    return SizedBox(
      height: height,
      child: OverflowBox(
        fit: OverflowBoxFit.deferToChild,
        maxHeight: math.max(height, fc.target),
        child: row,
      ),
    );
  }
}
