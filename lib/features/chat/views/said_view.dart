import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';
import '../lines/chat_line.dart';
import 'chat_scope.dart';
import 'file_look.dart';
import 'origin_words.dart';

/// What the user, or somebody else in a messenger, wrote.
class SaidView extends StatelessWidget {
  const SaidView(this.line, {super.key});

  final SaidLine line;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final ChatScope(:acts, :info) = ChatScope.of(context);
    final message = line.message;
    final id = message.id;
    final (state, progress) = switch (message.send) {
      Sent() || Queued() => (FcSendState.sent, null),
      Sending(:final progress) => (FcSendState.sending, progress),
      WaitingForMachine() => (FcSendState.waiting, null),
      NotSent(mayHaveArrived: true) => (FcSendState.unsure, null),
      NotSent() => (FcSendState.failed, null),
      Uncertain() => (FcSendState.unsure, null),
    };
    final question = switch (message.send) {
      NotSent(:final trouble) => trouble.question,
      _ => null,
    };
    final problem = switch (message.send) {
      _ when question != null && question.trim().isNotEmpty => words.revealed(
        question,
      ),
      NotSent(:final trouble) => words.trouble(trouble),
      _ => null,
    };
    final canTakeBack =
        message.send is WaitingForMachine || message.send is NotSent;
    final bubble = FcUserBubble(
      id: id,
      text: message.text,
      attachments: [
        for (final file in message.files)
          attachmentOf(
            words,
            file,
            progress: progress,
            sound: acts.sounds.of(file),
          ),
      ],
      onOpen: (attachment) => acts.open(
        message.files.firstWhere((file) => file.id == attachment.id),
        among: message.files,
      ),
      state: state,
      time: switch (message.at) {
        final at? => When.of(context).time(at),
        null => null,
      },
      actions: [
        // A tap on it plays, so what else can be done stands here.
        if (message.files.where((file) => acts.sounds.of(file) != null)
            case final sounds when sounds.length == 1)
          for (final action in acts.actionsOf(sounds.single))
            FcAction(
              label: action.label,
              icon: action.icon,
              section: 1,
              onSelected: action.onSelected,
            ),
        if (message.canEdit && info.can(Ability.edit))
          FcAction(
            label: words.appEdit,
            icon: FcIcon.edit,
            onSelected: () => acts.beginEditing(message),
          ),
        if (message.rowId != null && info.can(Ability.branch))
          FcAction(
            label: words.chatBranch,
            icon: FcIcon.fork,
            section: 1,
            onSelected: () => acts.branch(id),
          ),
      ],
      onRetry: message.send is NotSent || message.send is Uncertain
          ? () => acts.resend(id)
          : null,
      // The same once more means yes.
      retryLabel: question == null ? null : words.chatSendAnyway,
      problem: problem,
      onEdit: canTakeBack ? () => acts.takeBack(id) : null,
      onDiscard: canTakeBack ? () => acts.discard(id) : null,
    );
    final author = line.showsAuthor
        ? authorOf(words, message, acts.machineName)
        : null;
    final below = problem == null && message.wasSteering
        ? words.chatSteered
        : null;
    if (author == null && below == null) return bubble;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      spacing: FcSpace.x1,
      children: [
        if (author != null) _Aside(author),
        bubble,
        if (below != null) _Aside(below),
      ],
    );
  }
}

/// What the user says in a talk. It grows, and becomes a message.
class HearingView extends StatelessWidget {
  const HearingView(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.end,
    spacing: FcSpace.x1,
    children: [
      FcUserBubble(text: text),
      _Aside(context.words.chatListening),
    ],
  );
}

/// A quiet line that belongs to a message.
class _Aside extends StatelessWidget {
  const _Aside(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.only(start: FcSpace.x8),
    child: WholeWords(
      text,
      textAlign: TextAlign.end,
      style: context.type.footnote.copyWith(
        color: context.colors.textSecondary,
      ),
    ),
  );
}
