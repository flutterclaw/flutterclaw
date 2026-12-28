import 'package:flutter/widgets.dart';

import '../../app/strings.dart';
import '../../controls/button.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../../material/soft_size.dart';
import '../attachments/attachment.dart';
import '../attachments/chip.dart';
import '../attachments/voice_message.dart';
import '../markdown/direction.dart';
import '../quiet.dart';
import 'controller.dart';

/// What will be sent with the text: the message that is answered, and files.
class ComposerTray extends StatelessWidget {
  const ComposerTray({required this.controller, this.onOpen, super.key});

  final FcComposerController controller;
  final ValueChanged<FcAttachment>? onOpen;

  /// The next one shows a little, as with other files.
  static const double _soundWidth = 300;

  @override
  Widget build(BuildContext context) {
    final quote = controller.quote;
    final attachments = controller.attachments;
    return ClipRRect(
      // Files that scroll end at the corners of the capsule.
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(context.fc.shape.composer),
      ),
      child: SoftSize(
        alignment: Alignment.bottomCenter,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (quote != null)
              _Quote(text: quote, onRemove: () => controller.quote = null),
            if (attachments.isNotEmpty)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(
                  FcSpace.x2,
                  FcSpace.x2,
                  FcSpace.x2,
                  0,
                ),
                child: Row(
                  spacing: FcSpace.x2,
                  children: [
                    for (final attachment in attachments)
                      if (attachment.sound case final sound?)
                        SizedBox(
                          key: ValueKey(attachment.id),
                          width: _soundWidth,
                          child: FcVoiceMessage(
                            attachment: attachment,
                            sound: sound,
                            place: FcVoicePlace.waiting,
                            onRemove: () => controller.detach(attachment.id),
                          ),
                        )
                      else
                        FcAttachmentChip(
                          key: ValueKey(attachment.id),
                          attachment: attachment,
                          onTap: onOpen == null
                              ? null
                              : () => onOpen!(attachment),
                          onRemove: () => controller.detach(attachment.id),
                        ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Quote extends StatelessWidget {
  const _Quote({required this.text, required this.onRemove});

  final String text;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.only(start: FcSpace.x4, top: 6),
    child: Row(
      children: [
        FcIconView(
          FcIcon.reply,
          size: symbolSize(context, 18),
          color: AgentTint.of(context).solid,
        ),
        const SizedBox(width: FcSpace.x2),
        Expanded(
          child: NaturalText(
            text,
            maxLines: 2,
            style: context.type.footnote.copyWith(
              color: context.colors.textSecondary,
            ),
          ),
        ),
        FcIconButton(
          icon: FcIcon.close,
          label: context.strings.remove,
          size: FcButtonSize.small,
          tint: quietTint(context.colors),
          onPressed: onRemove,
        ),
      ],
    ),
  );
}
