import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';
import 'chat_scope.dart';
import 'command_output.dart';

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
    if (notice.chatId case final chat?) {
      return FcReceipt(
        icon: FcIcon.chats,
        text: words.chatGoesOnElsewhere,
        time: time,
        onTap: () => ChatScope.of(context).acts.openHelper(chat),
      );
    }
    return switch (notice.kind) {
      NoticeKind.compacted => FcReceipt(
        icon: FcIcon.history,
        text: words.chatCompacted,
        time: time,
        // Not every machine tells what it has written down.
        onTap: text.isEmpty ? null : () => _showSummary(context, text),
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
      NoticeKind.commandOutput => CommandOutput(text, id: notice.id),
      NoticeKind.message => _said(context, text, FcIcon.info, time),
      NoticeKind.warning => _said(context, text, FcIcon.warning, time),
    };
  }

  static void _showSummary(BuildContext context, String text) => unawaited(
    showFcSheet<void>(
      context,
      title: context.words.chatSummary,
      builder: (context) => SingleChildScrollView(
        padding: const EdgeInsets.all(FcSpace.x4),
        child: SafeArea(
          top: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: FcSpace.x4,
            children: [
              WholeWords(
                context.words.chatSummaryWhat,
                style: context.type.footnote.copyWith(
                  color: context.colors.textSecondary,
                ),
              ),
              FcMarkdown(text: text),
            ],
          ),
        ),
      ),
    ),
  );

  /// Bold, code and links, as machines write them into what they tell.
  static final RegExp _marks = RegExp(r'\*\*|`|\]\(');

  /// One line stays a line. More of it is read like a message.
  Widget _said(BuildContext context, String text, FcIcon icon, String? time) =>
      text.length <= 80 && !text.contains('\n') && !_marks.hasMatch(text)
      ? FcReceipt(icon: icon, text: text, time: time)
      : FcCard(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: FcSpace.x3,
            children: [
              FcIconView(
                icon,
                size: symbolSize(context, 20),
                color: context.colors.textSecondary,
              ),
              Expanded(child: FcMarkdown(text: text)),
            ],
          ),
        );
}
