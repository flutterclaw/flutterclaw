import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/look/origins.dart';
import '../../../app/parts/model_sheet.dart';
import '../../../app/state/preferences.dart' show PictureLoading;
import '../../../words/words.dart';
import '../lines/chat_line.dart';
import 'chat_scope.dart';
import 'made_files.dart';

/// What the agent answered, or is writing right now.
class AnswerView extends StatelessWidget {
  const AnswerView(this.line, {super.key});

  final ReplyLine line;

  @override
  Widget build(BuildContext context) {
    final ChatScope(:acts, :agent, :texts) = ChatScope.of(context);
    final reply = line.reply;
    if (reply.live case final live?) {
      return FcReply.live(stream: texts.of(live), agent: agent.name);
    }
    final text = ValueListenableBuilder(
      valueListenable: acts.reading,
      builder: (context, reading, _) =>
          _finished(context, isReading: reading == reply.id),
    );
    if (reply.files.isEmpty) return text;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: FcSpace.x3,
      children: [
        MadeFiles(reply.files),
        if (reply.text.isNotEmpty ||
            reply.end != ReplyEnd.complete ||
            reply.footer != null ||
            reply.delivery != null)
          text,
      ],
    );
  }

  /// What answered, and what was different about it.
  static String? _how(Words words, AgentReply reply) {
    final parts = [
      if (reply.model case final model?) words.chatAnsweredBy(model),
      ...switch (reply.standsInFor) {
        'battery' => [words.chatAnsweredBattery],
        'offline' => [words.chatAnsweredOffline],
        _ => const <String>[],
      },
      if (reply.effort case final effort?)
        words.chatAnsweredThinking(words.effort(effort)),
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  /// Behind why the answer is not in the messenger it was for.
  static String _undelivered(Words words, Undelivered delivery) {
    final messenger = originName(delivery.channel);
    return switch (delivery.state) {
      UndeliveredState.waiting => words.chatDeliveryWaits(messenger),
      UndeliveredState.unknown => words.chatMaybeDelivered(messenger),
      UndeliveredState.failed => switch (delivery.reason) {
        final reason? => words.chatNotDelivered(
          messenger,
          words.revealed(reason),
        ),
        null => words.chatNotDeliveredPlain(messenger),
      },
    };
  }

  Widget _finished(BuildContext context, {required bool isReading}) {
    final words = context.words;
    final ChatScope(:acts, :agent, :info) = ChatScope.of(context);
    final reply = line.reply;
    final note = switch (reply.end) {
      ReplyEnd.stopped => words.chatStopped,
      ReplyEnd.cut => words.chatCut,
      // What broke is said in a card of its own.
      ReplyEnd.failed || ReplyEnd.complete => _how(words, reply),
    };
    final shown = withoutFailureSign(reply.text);
    final canContinue = reply.end == ReplyEnd.cut && line.isLast;
    return FcReply(
      text: shown,
      agent: agent.name,
      showActions: line.isLast && reply.text.isNotEmpty,
      time: switch (reply.at) {
        final at? => When.of(context).time(at),
        null => null,
      },
      note: switch (reply.delivery) {
        final delivery? => [?note, _undelivered(words, delivery)].join('\n'),
        null => note,
      },
      noteAction: canContinue ? words.chatContinue : null,
      onNoteAction: canContinue ? acts.askToContinue : null,
      footer: reply.footer,
      pictures: switch (ChatScope.of(context).pictures) {
        PictureLoading.always => {
          for (final address in reply.pictures) ?Uri.tryParse(address),
        },
        PictureLoading.ask => const {},
      },
      actions: [
        if (reply.text.isNotEmpty)
          FcAction(
            label: isReading ? words.chatHush : words.chatListen,
            icon: isReading ? FcIcon.stop : FcIcon.speaker,
            onSelected: () => acts.read(reply.id, shown),
          ),
        if (line.isLast)
          FcAction(
            label: words.chatRegenerate,
            icon: FcIcon.retry,
            onSelected: acts.regenerate,
          ),
        if (reply.rowId != null && info.can(Ability.branch))
          FcAction(
            label: words.chatBranch,
            icon: FcIcon.fork,
            section: 1,
            onSelected: () => acts.branch(reply.id),
          ),
        if (reply.text.isNotEmpty)
          FcAction(
            label: words.appShare,
            icon: FcIcon.share,
            section: 1,
            onSelected: () => acts.shareText(shown),
          ),
        if (reply.text.isNotEmpty)
          FcAction(
            label: words.chatReport,
            icon: FcIcon.warning,
            section: 1,
            onSelected: () => acts.report(shown, model: reply.model),
          ),
      ],
    );
  }
}
