import 'package:flutter/widgets.dart';

import '../../controls/feedback/spinner.dart';
import '../../controls/tappable.dart';
import '../../foundation/icons.dart';
import '../../foundation/large_text.dart';
import '../../foundation/metrics.dart';
import '../../foundation/motion.dart';
import '../../foundation/theme.dart';
import '../markdown/direction.dart';

/// How an option shows that it is chosen.
enum OptionMark {
  /// It answers at once.
  none,

  /// One of several.
  dot,

  /// Any of several.
  box,
}

/// One possible answer.
class OptionRow extends StatelessWidget {
  const OptionRow({
    required this.label,
    required this.mark,
    required this.selected,
    required this.onTap,
    this.detail,
    this.busy = false,
    super.key,
  });

  final String label;
  final String? detail;
  final OptionMark mark;
  final bool selected;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final colors = fc.colors;
    final tint = AgentTint.of(context);
    final ink = selected
        ? tint.onContainer
        : onTap == null
        ? colors.textTertiary
        : colors.text;
    final sign = mark == OptionMark.none
        ? null
        : _Mark(round: mark == OptionMark.dot, selected: selected);
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        NaturalText(label, style: fc.type.body.copyWith(color: ink)),
        if (detail case final detail?)
          NaturalText(
            detail,
            style: fc.type.footnote.copyWith(
              color: selected ? tint.onContainer : colors.textSecondary,
            ),
          ),
      ],
    );
    return MergeSemantics(
      child: Semantics(
        container: true,
        button: mark == OptionMark.none ? true : null,
        inMutuallyExclusiveGroup: mark == OptionMark.dot,
        checked: mark == OptionMark.none ? null : selected,
        selected: mark == OptionMark.none && selected ? true : null,
        enabled: onTap != null,
        onTap: onTap,
        child: TappableSurface(
          color: selected ? tint.container : colors.fill,
          radius: fc.shape.well,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: hasHugeText(context)
                  // Beside the mark long words would be torn.
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: FcSpace.x2,
                      children: [
                        if (sign != null)
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: sign,
                          ),
                        words,
                        if (busy) FcSpinner(color: ink),
                      ],
                    )
                  : Row(
                      spacing: FcSpace.x3,
                      children: [
                        ?sign,
                        Expanded(child: words),
                        if (busy) FcSpinner(color: ink),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Mark extends StatelessWidget {
  const _Mark({required this.round, required this.selected});

  final bool round;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final tint = AgentTint.of(context);
    final size = symbolSize(context, 22);
    final side = BorderSide(
      color: selected ? tint.solid : fc.colors.outline,
      width: 1.5,
    );
    return AnimatedContainer(
      duration: fc.motion.duration(FcMove.fade),
      width: size,
      height: size,
      decoration: ShapeDecoration(
        color: selected ? tint.solid : tint.solid.withValues(alpha: 0),
        shape: round
            ? CircleBorder(side: side)
            : fc.shape.rounded(6, side: side),
      ),
      child: selected
          ? FcIconView(FcIcon.check, size: size * 0.68, color: tint.onSolid)
          : null,
    );
  }
}
