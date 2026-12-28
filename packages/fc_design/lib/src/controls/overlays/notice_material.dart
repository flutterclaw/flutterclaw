import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Theme;

import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../focus_mark.dart';
import '../tappable.dart';

import 'notice_center.dart';
import 'notice_line.dart';

/// The snackbar of Material 3. The only surface in inverted colors.
class MaterialNotice extends StatelessWidget {
  const MaterialNotice(this.notice, {required this.onAction, super.key});

  final Notice notice;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final scheme = Theme.of(context).colorScheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: FcSpace.form),
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: scheme.inverseSurface,
          shape: fc.shape.rounded(fc.shape.well),
          shadows: [
            BoxShadow(
              color: fc.colors.shadow.withValues(alpha: 0.2),
              blurRadius: 8,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Padding(
          padding: EdgeInsetsDirectional.only(
            start: FcSpace.x4,
            end: onAction == null ? FcSpace.x4 : FcSpace.x1,
          ),
          child: NoticeLine(
            text: WholeWords(
              notice.text,
              style: fc.type.callout.copyWith(color: scheme.onInverseSurface),
            ),
            icon: notice.icon == null
                ? null
                : FcIconView(
                    notice.icon!,
                    size: MediaQuery.textScalerOf(context).scale(FcSpace.x5),
                    color: scheme.onInverseSurface,
                  ),
            action: onAction == null
                ? null
                : _Action(notice.action!, scheme.inversePrimary, onAction!),
            minHeight: FcSpace.x12,
            // On a phone it is as wide as the content above it.
            fill: FcWidth.of(context) == FcWidth.compact,
          ),
        ),
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action(this.label, this.color, this.onTap);

  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    label: label,
    onTap: onTap,
    excludeSemantics: true,
    child: TappableSurface(
      color: color.withValues(alpha: 0),
      radius: context.fc.shape.well - FcSpace.x1,
      onTap: onTap,
      focusColor: color,
      // It is as high as the notice.
      focusGap: MaterialOutline.inside,
      child: MinTarget(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: FcSpace.x3),
          child: WholeWords(
            label,
            style: context.type.button.copyWith(color: color),
          ),
        ),
      ),
    ),
  );
}
