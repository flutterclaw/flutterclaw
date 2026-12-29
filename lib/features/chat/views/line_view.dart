import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/parts/ask_card.dart';
import '../../../app/parts/lend_card.dart';
import '../../../words/words.dart';
import '../lines/chat_line.dart';
import 'answer_view.dart';
import 'chat_scope.dart';
import 'failure_view.dart';
import 'made_files.dart';
import 'notice_view.dart';
import 'said_view.dart';
import 'side_view.dart';
import 'todo_card.dart';
import 'work_view.dart';

/// Shows one line of a chat.
class LineView extends StatelessWidget {
  const LineView(this.line, {super.key});

  final ChatLine line;

  @override
  Widget build(BuildContext context) => switch (line) {
    TimeLine(:final at) => FcTimeMark(When.of(context).full(at)),
    final SaidLine line => SaidView(line),
    HearingLine(:final text) => HearingView(text),
    final ReplyLine line => AnswerView(line),
    StartLine(:final since) => StartView(since: since),
    WorkLine(:final work) => WorkView(work),
    MadeLine(:final files) => MadeFiles(files),
    TodoLine(:final list, :final isAtWork) => TodoCard(
      list,
      isAtWork: isAtWork,
    ),
    AskLine(:final item, :final index, :final count) => AskCard(
      item.ask,
      state: item.state,
      index: index,
      count: count,
    ),
    LendLine(:final lending, :final index, :final count) => LendCard(
      lending,
      index: index,
      count: count,
    ),
    final FailureLine line => FailureView(line),
    NoticeLine(:final notice) => NoticeView(notice),
    SideLine(:final side) => SideView(side),
    NextLine(:final texts) => _Next(texts),
    OlderFailedLine() => const _OlderFailed(),
  };
}

class _Next extends StatelessWidget {
  const _Next(this.texts);

  final List<String> texts;

  @override
  Widget build(BuildContext context) => FcSuggestions(
    suggestions: [
      for (final text in texts.take(4))
        FcSuggestion(
          label: text,
          onTap: () => ChatScope.of(context).acts.send(ChatMessage(text: text)),
        ),
    ],
  );
}

class _OlderFailed extends StatelessWidget {
  const _OlderFailed();

  @override
  Widget build(BuildContext context) => FcFailure(
    title: context.words.chatOlderFailed,
    icon: FcIcon.offline,
    tone: FcTone.neutral,
    action: context.words.appTryAgain,
    onAction: () => LoadOlderNotification().dispatch(context),
  );
}

/// The user wants the older messages after all.
class LoadOlderNotification extends Notification {}
