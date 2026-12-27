import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';
import 'chat_scope.dart';

/// Something that nobody said: a quiet line, or a card for what a command
/// answered.
class NoticeView extends StatelessWidget {
  const NoticeView(this.notice, {super.key});

  final ChatNotice notice;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final text = notice.text.trim();
    final time = switch (notice.at) {
      final at? => When.of(context).time(at),
      null => null,
    };
    return switch (notice.kind) {
      NoticeKind.compacted => FcReceipt(
        icon: FcIcon.history,
        text: words.chatCompacted,
        time: time,
      ),
      NoticeKind.rewound => FcReceipt(
        icon: FcIcon.undo,
        text: words.chatRewound,
        time: time,
      ),
      NoticeKind.modelChanged => FcReceipt(
        icon: FcIcon.model,
        text: words.chatModelNow(text),
        time: time,
      ),
      NoticeKind.commandOutput => FcCard(
        child: FcMarkdown(
          text: text,
          onLink: ChatScope.of(context).acts.openLink,
        ),
      ),
      NoticeKind.message => _said(context, text, FcIcon.info, time),
      NoticeKind.warning => _said(context, text, FcIcon.warning, time),
    };
  }

  /// One line stays a line. More of it is read like a message.
  Widget _said(BuildContext context, String text, FcIcon icon, String? time) =>
      text.length <= 80 && !text.contains('\n')
      ? FcReceipt(icon: icon, text: text, time: time)
      : FcCard(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: FcSpace.x3,
            children: [
              FcIconView(icon, size: 20, color: context.colors.textSecondary),
              Expanded(
                child: FcMarkdown(
                  text: text,
                  onLink: ChatScope.of(context).acts.openLink,
                ),
              ),
            ],
          ),
        );
}
