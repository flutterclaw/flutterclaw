import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/state/live_watch.dart';
import '../../../words/words.dart';
import 'chat_scope.dart';

/// What the user asked beside the conversation, and what came of it. It stands
/// on a card of its own, because the agent of the conversation knows nothing of
/// it.
class SideView extends StatelessWidget {
  const SideView(this.side, {super.key});

  final SideItem side;

  bool get _isTask => side.kind == SideKind.task;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final type = context.type;
    final colors = context.colors;
    final quiet = type.callout.copyWith(color: colors.textSecondary);
    final isWaiting = side.state is SideWaiting;
    final said = _said(words);
    // What a task asks for is asked in its own chat.
    final waitsForUser =
        _isTask &&
        isWaiting &&
        ChatScope.of(context).acts.machine.asks
            .watch(context)
            .any((ask) => ask.chat.chatId == side.chat?.chatId);
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: FcCard(
        child: SoftSize(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: FcSpace.x2,
            children: [
              _Title(
                waitsForUser ? words.chatWaitsForYou : _title(words),
                icon: waitsForUser
                    ? FcIcon.question
                    : (isWaiting ? null : _icon),
                needsUser: waitsForUser,
              ),
              if (side.ask case final ask?)
                NaturalText(
                  ask,
                  style: type.headline.copyWith(color: colors.text),
                ),
              if (side.state case SideAnswered(:final text)
                  when text.isNotEmpty)
                _Answer(side, text)
              else if (said != null)
                WholeWords(said, style: type.body.copyWith(color: colors.text)),
              WholeWords(
                isWaiting ? words.chatSideGoOn : words.chatSideKept,
                style: quiet,
              ),
              // A Hermes server shows that chat only when the task is over. A
              // machine on which the task can ask the user has it at once.
              if (side.chat case final chat? when !isWaiting || waitsForUser)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FcButton(
                    label: words.chatSideOpen,
                    kind: FcButtonKind.secondary,
                    size: FcButtonSize.small,
                    tint: AgentTint.of(context),
                    onPressed: () =>
                        ChatScope.of(context).acts.openHelper(chat.chatId),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  FcIcon get _icon => switch (side.state) {
    SideFailed() => FcIcon.failed,
    SideLost() => FcIcon.offline,
    _ => _isTask ? FcIcon.done : FcIcon.question,
  };

  String _title(Words words) => switch (side.state) {
    SideWaiting() => _isTask ? words.chatSideWorking : words.chatSideAnswering,
    SideAnswered() => _isTask ? words.chatSideDone : words.chatSideAnswered,
    SideFailed() => _isTask ? words.chatSideTaskFailed : words.chatSideFailed,
    SideLost() => _isTask ? words.chatSideTaskLost : words.chatSideLost,
  };

  /// What there is to say in place of an answer.
  String? _said(Words words) => switch (side.state) {
    SideWaiting() => null,
    SideAnswered() => words.chatSideEmpty,
    SideFailed(
      trouble: Trouble(kind: TroubleKind.refusedByMachine, :final detail?),
    ) =>
      words.revealed(detail),
    SideFailed(:final trouble) => words.trouble(trouble),
    SideLost() when !_isTask => words.chatSideLostMore,
    SideLost() when side.chat != null => words.chatSideTaskLostMore,
    SideLost() => words.chatSideTaskUnknown,
  };
}

/// How far it is. A screen reader hears when that changes.
class _Title extends StatefulWidget {
  const _Title(this.text, {required this.icon, required this.needsUser});

  final String text;

  /// Null while something goes on.
  final FcIcon? icon;
  final bool needsUser;

  @override
  State<_Title> createState() => _TitleState();
}

class _TitleState extends State<_Title> {
  @override
  void didUpdateWidget(_Title old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) announceOnApple(context, widget.text);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final color = widget.needsUser
        ? colors.tone(FcTone.needsYou).ink
        : colors.textSecondary;
    final style = context.type.callout.copyWith(color: color);
    final size = MediaQuery.textScalerOf(context).scale(18);
    return Semantics(
      container: true,
      liveRegion: !context.fc.isApple,
      child: Row(
        spacing: FcSpace.x2,
        children: [
          if (widget.icon case final icon?)
            FcIconView(icon, size: size, color: color)
          else
            FcSpinner(size: size, color: color),
          Expanded(child: WholeWords(widget.text, style: style)),
        ],
      ),
    );
  }
}

class _Answer extends StatelessWidget {
  const _Answer(this.side, this.text);

  final SideItem side;
  final String text;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final ChatScope(:acts, :agent) = ChatScope.of(context);
    return ValueListenableBuilder(
      valueListenable: acts.reading,
      builder: (context, reading, _) => FcReply(
        text: text,
        agent: agent.name,
        onLink: acts.openLink,
        actions: [
          FcAction(
            label: reading == side.id ? words.chatHush : words.chatListen,
            icon: reading == side.id ? FcIcon.stop : FcIcon.speaker,
            onSelected: () => acts.read(side.id, text),
          ),
          FcAction(
            label: words.appShare,
            icon: FcIcon.share,
            section: 1,
            onSelected: () => acts.shareText(text),
          ),
        ],
      ),
    );
  }
}
