import 'package:flutter/widgets.dart';

import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../button.dart';
import 'notice_center.dart';
import 'notice_line.dart';
import 'overlay.dart';

/// A capsule like those the system shows for a finished action.
class AppleNotice extends StatelessWidget {
  const AppleNotice(this.notice, {required this.onAction, super.key});

  final Notice notice;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    return ConstrainedBox(
      constraints: const BoxConstraints(
        minHeight: FcSpace.x12,
        maxWidth: FcSpace.form * 0.75,
      ),
      child: ApplePanel(
        radius: FcSpace.x6,
        child: Padding(
          padding: EdgeInsetsDirectional.only(
            start: FcSpace.x5,
            end: onAction == null ? FcSpace.x5 : FcSpace.x2,
          ),
          child: NoticeLine(
            text: DefaultTextStyle.merge(
              style: fc.type.callout.copyWith(
                color: fc.colors.text,
                fontWeight: FontWeight.w500,
              ),
              child: WholeWords(notice.text),
            ),
            icon: notice.icon == null
                ? null
                : FcIconView(
                    notice.icon!,
                    size: MediaQuery.textScalerOf(context).scale(FcSpace.x5),
                    color: fc.colors.textSecondary,
                  ),
            action: onAction == null
                ? null
                : FcButton(
                    label: notice.action!,
                    kind: FcButtonKind.plain,
                    size: FcButtonSize.small,
                    onPressed: onAction,
                  ),
            minHeight: FcSpace.x12,
          ),
        ),
      ),
    );
  }
}
