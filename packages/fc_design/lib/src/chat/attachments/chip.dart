import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../app/strings.dart';
import '../../controls/feedback/progress.dart';
import '../../controls/one_line.dart';
import '../../controls/pressable.dart';
import '../../controls/tappable.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import 'attachment.dart';
import 'picture.dart';

/// Something that waits in the composer to be sent: a thumbnail for a picture, a
/// small card for a file.
class FcAttachmentChip extends StatelessWidget {
  const FcAttachmentChip({
    required this.attachment,
    this.onTap,
    this.onRemove,
    super.key,
  });

  final FcAttachment attachment;
  final VoidCallback? onTap;
  final VoidCallback? onRemove;

  static const double _side = 64;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final colors = fc.colors;
    final failed = attachment.failure != null;
    final danger = colors.tone(FcTone.danger);
    final radius = FcShape.inner(fc.shape.composer, FcSpace.x2);
    // Next to other chips the name may not take the whole row.
    final height = math.max(
      _side,
      MediaQuery.textScalerOf(context).scale(38) + FcSpace.x4,
    );
    final content = attachment.isPicture
        ? SizedBox(
            width: height,
            height: height,
            child: ClipPath(
              clipper: ShapeBorderClipper(shape: fc.shape.rounded(radius)),
              child: Picture(attachment: attachment, label: ''),
            ),
          )
        : ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: math.min(
                MediaQuery.textScalerOf(context).scale(220),
                MediaQuery.widthOf(context) - 2 * FcSpace.x6,
              ),
              minHeight: height,
            ),
            child: Padding(
              padding: EdgeInsetsDirectional.only(
                start: FcSpace.x3,
                end: onRemove == null ? FcSpace.x3 : FcSpace.x8,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 10,
                children: [
                  FcIconView(
                    failed ? FcIcon.failed : attachment.kind.icon,
                    size: 22,
                    color: failed ? danger.ink : AgentTint.of(context).solid,
                  ),
                  Flexible(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FcOneLine(
                          attachment.name,
                          style: fc.type.callout.copyWith(color: colors.text),
                        ),
                        if (attachment.failure ?? attachment.detail
                            case final detail?)
                          Text(
                            detail,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: fc.type.footnote.copyWith(
                              color: failed ? danger.ink : colors.textSecondary,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Stack(
        children: [
          Semantics(
            container: true,
            button: onTap != null ? true : null,
            image: attachment.isPicture ? true : null,
            label: [
              attachment.name,
              ?attachment.failure ?? attachment.detail,
            ].join(', '),
            onTap: onTap,
            excludeSemantics: true,
            child: TappableSurface(
              color: colors.fill,
              radius: radius,
              side: failed ? BorderSide(color: danger.ink) : BorderSide.none,
              onTap: onTap,
              child: content,
            ),
          ),
          if (attachment.progress case final progress?)
            Positioned(
              left: FcSpace.x2,
              right: FcSpace.x2,
              bottom: 6,
              child: FcProgress(value: progress),
            ),
          if (onRemove != null)
            PositionedDirectional(
              top: 0,
              end: 0,
              child: _Remove(name: attachment.name, onPressed: onRemove!),
            ),
        ],
      ),
    );
  }
}

/// A small cross in the corner with room for a finger.
class _Remove extends StatelessWidget {
  const _Remove({required this.name, required this.onPressed});

  final String name;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      container: true,
      button: true,
      label: '${context.strings.remove}, $name',
      onTap: onPressed,
      excludeSemantics: true,
      child: Pressable(
        onTap: onPressed,
        builder: (context, state) => SizedBox.square(
          dimension: context.fc.target,
          child: Align(
            alignment: AlignmentDirectional.topEnd,
            child: Padding(
              padding: const EdgeInsets.all(5),
              child: FocusRing(
                visible: state.focused,
                radius: 11,
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: colors.text.withValues(
                      alpha: state.pressed ? 0.9 : 0.7,
                    ),
                    shape: BoxShape.circle,
                  ),
                  child: FcIconView(FcIcon.close, size: 13, color: colors.page),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
