import 'package:flutter/widgets.dart';

import '../../app/strings.dart';
import '../../controls/action.dart';
import '../../controls/button.dart';
import '../../controls/feedback/surfaces.dart';
import '../../controls/overlays/menu_region.dart';
import '../../foundation/icons.dart';
import '../../foundation/large_text.dart';
import '../../foundation/metrics.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../quiet.dart';
import 'attachment.dart';

/// A file in the conversation. A tap opens it.
class FcFileCard extends StatelessWidget {
  const FcFileCard({
    required this.attachment,
    required this.onOpen,
    this.actions = const [],
    super.key,
  });

  final FcAttachment attachment;
  final VoidCallback? onOpen;

  /// Share, save and what else can be done with it.
  final List<FcAction> actions;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final tint = AgentTint.of(context);
    final failure = attachment.failure;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      // A screen reader finds the same behind the button at the end.
      child: MenuRegion(
        actions: actions,
        builder: (context, _) => FcCard(
          padding: const EdgeInsetsDirectional.fromSTEB(
            FcSpace.x3,
            10,
            FcSpace.x1,
            10,
          ),
          onTap: onOpen,
          child: Row(
            children: [
              ExcludeSemantics(
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: ShapeDecoration(
                    color: tint.container,
                    shape: fc.shape.rounded(10),
                  ),
                  child: FcIconView(
                    attachment.kind.icon,
                    size: 22,
                    color: tint.onContainer,
                  ),
                ),
              ),
              const SizedBox(width: FcSpace.x3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    WholeWords(
                      attachment.name,
                      maxLines: linesFor(context, 2),
                      style: fc.type.callout.copyWith(
                        color: fc.colors.text,
                        fontWeight: fc.type.headline.fontWeight,
                      ),
                    ),
                    if (failure ?? attachment.detail case final detail?)
                      WholeWords(
                        detail,
                        style: fc.type.footnote.copyWith(
                          color: failure == null
                              ? fc.colors.textSecondary
                              : fc.colors.tone(FcTone.danger).ink,
                        ),
                      ),
                  ],
                ),
              ),
              if (actions.isNotEmpty)
                FcIconButton(
                  icon: FcIcon.more,
                  label: context.strings.more,
                  tint: quietTint(fc.colors),
                  onPressed: null,
                  menu: actions,
                )
              else
                const SizedBox(width: FcSpace.x2),
            ],
          ),
        ),
      ),
    );
  }
}
