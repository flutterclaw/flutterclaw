import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../foundation/icons.dart';
import '../foundation/metrics.dart';
import '../foundation/motion.dart';
import '../foundation/theme.dart';
import '../material/motion.dart';
import 'apple_colors.dart';
import 'haptics.dart';
import 'pressable.dart';

/// The segmented control of iOS 26. The chosen segment slides, and follows a
/// finger that moves over the control.
class AppleSegments extends StatefulWidget {
  const AppleSegments({
    required this.texts,
    required this.selected,
    required this.onChoose,
    required this.stacked,
    super.key,
  });

  final List<String> texts;
  final int selected;
  final ValueChanged<int>? onChoose;
  final bool stacked;

  @override
  State<AppleSegments> createState() => _AppleSegmentsState();
}

class _AppleSegmentsState extends State<AppleSegments> {
  /// The segment under a finger that drags, before it is chosen.
  int? _dragged;
  int? _pressed;
  var _focused = false;

  int get _count => widget.texts.length;

  int _at(double x) {
    final share = (x / context.size!.width).clamp(0.0, 0.999);
    final index = (share * _count).floor();
    return Directionality.of(context) == TextDirection.rtl
        ? _count - 1 - index
        : index;
  }

  void _drag(double x) {
    final index = _at(x);
    if (index == _dragged) return;
    if (_dragged != null) FcHaptics.selection();
    setState(() => _dragged = index);
  }

  void _drop() {
    final index = _dragged;
    setState(() => _dragged = _pressed = null);
    if (index != null) widget.onChoose!(index);
  }

  void _step(int by) {
    final next = (widget.selected + by).clamp(0, _count - 1);
    if (next != widget.selected) widget.onChoose!(next);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.stacked) return _Stacked(widget);
    final fc = context.fc;
    final enabled = widget.onChoose != null;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final shown = _dragged ?? widget.selected;
    final style = fc.type.footnote;
    final height = MediaQuery.textScalerOf(context).scale(18) + 14;

    return FocusableActionDetector(
      enabled: enabled,
      shortcuts: {
        const SingleActivator(LogicalKeyboardKey.arrowRight): _MoveIntent(
          rtl ? -1 : 1,
        ),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): _MoveIntent(
          rtl ? 1 : -1,
        ),
      },
      actions: {
        _MoveIntent: CallbackAction<_MoveIntent>(
          onInvoke: (intent) => _step(intent.by),
        ),
      },
      onShowFocusHighlight: (value) => setState(() => _focused = value),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTapDown: enabled
            ? (details) =>
                  setState(() => _pressed = _at(details.localPosition.dx))
            : null,
        onTapCancel: enabled ? () => setState(() => _pressed = null) : null,
        onTapUp: enabled
            ? (details) {
                setState(() => _pressed = null);
                widget.onChoose!(_at(details.localPosition.dx));
              }
            : null,
        onHorizontalDragStart: enabled
            ? (details) => _drag(details.localPosition.dx)
            : null,
        onHorizontalDragUpdate: enabled
            ? (details) => _drag(details.localPosition.dx)
            : null,
        onHorizontalDragEnd: enabled ? (_) => _drop() : null,
        onHorizontalDragCancel: enabled
            ? () => setState(() => _dragged = _pressed = null)
            : null,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: fc.target),
          child: Center(
            heightFactor: 1,
            child: FocusRing(
              visible: _focused,
              radius: 100,
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  color: fc.colors.fill,
                  shape: const StadiumBorder(),
                ),
                child: SizedBox(
                  height: height,
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: Stack(
                      children: [
                        if (shown >= 0)
                          SpringBuilder(
                            value: shown.toDouble(),
                            move: FcMove.regular,
                            builder: (context, at, child) => Align(
                              alignment: AlignmentDirectional(
                                at / (_count - 1) * 2 - 1,
                                0,
                              ),
                              child: child,
                            ),
                            child: FractionallySizedBox(
                              widthFactor: 1 / _count,
                              heightFactor: 1,
                              child: SpringBuilder(
                                value: _dragged != null || _pressed == shown
                                    ? 0.95
                                    : 1,
                                builder: (context, scale, child) =>
                                    Transform.scale(scale: scale, child: child),
                                child: DecoratedBox(
                                  decoration: ShapeDecoration(
                                    color: fc.colors.segment,
                                    shape: const StadiumBorder(),
                                    shadows: [
                                      BoxShadow(
                                        color: fc.colors.shadow.withValues(
                                          alpha: fc.colors.shadow.a * 0.6,
                                        ),
                                        blurRadius: 4,
                                        offset: const Offset(0, 1),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        Row(
                          children: [
                            for (final (index, text) in widget.texts.indexed)
                              Expanded(
                                child: Semantics(
                                  container: true,
                                  button: true,
                                  inMutuallyExclusiveGroup: true,
                                  selected: index == widget.selected,
                                  enabled: enabled,
                                  onTap: enabled
                                      ? () => widget.onChoose!(index)
                                      : null,
                                  child: Center(
                                    child: Opacity(
                                      opacity:
                                          index == _pressed && index != shown
                                          ? 0.4
                                          : 1,
                                      child: Text(
                                        text,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: style.copyWith(
                                          color: enabled
                                              ? fc.colors.text
                                              : fc.colors.textTertiary,
                                          fontWeight: index == shown
                                              ? FontWeight.w600
                                              : FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MoveIntent extends Intent {
  const _MoveIntent(this.by);

  final int by;
}

/// The options below each other with a checkmark at the chosen one.
class _Stacked extends StatelessWidget {
  const _Stacked(this.segments);

  final AppleSegments segments;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final onChoose = segments.onChoose;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: fc.colors.fill,
        shape: fc.shape.rounded(fc.shape.field),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, text) in segments.texts.indexed)
            Semantics(
              container: true,
              button: true,
              inMutuallyExclusiveGroup: true,
              selected: index == segments.selected,
              enabled: onChoose != null,
              onTap: onChoose == null ? null : () => onChoose(index),
              child: Pressable(
                onTap: onChoose == null ? null : () => onChoose(index),
                builder: (context, state) => FocusRing(
                  visible: state.focused,
                  radius: fc.shape.field,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: fc.target),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: FcSpace.x3,
                        vertical: FcSpace.x2,
                      ),
                      child: Opacity(
                        opacity: state.pressed ? 0.4 : 1,
                        child: Row(
                          spacing: FcSpace.x2,
                          children: [
                            Expanded(
                              child: Text(
                                text,
                                style: fc.type.footnote.copyWith(
                                  color: onChoose == null
                                      ? fc.colors.textTertiary
                                      : fc.colors.text,
                                  fontWeight: index == segments.selected
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                ),
                              ),
                            ),
                            if (index == segments.selected)
                              FcIconView(
                                FcIcon.check,
                                size: 18,
                                color: onChoose == null
                                    ? fc.colors.textTertiary
                                    : fc.colors.accent,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
