import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/needs_you.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../words/words.dart';
import '../../talk/talk_desk.dart';
import '../chat_acts.dart';
import '../lines/chat_lines.dart';
import '../lines/live_texts.dart';
import '../lines/work_teller.dart';
import 'chat_scope.dart';
import 'line_view.dart';

/// Everything between the title and the message field.
class Conversation extends ConsumerStatefulWidget {
  const Conversation({
    required this.acts,
    required this.lines,
    required this.texts,
    required this.empty,
    super.key,
  });

  final ChatActs acts;
  final ChatLines lines;
  final LiveTexts texts;

  /// While nothing has been said.
  final Widget empty;

  @override
  ConsumerState<Conversation> createState() => _ConversationState();
}

class _ConversationState extends ConsumerState<Conversation> {
  /// The widget of each line. The same one as long as the line is the same, so
  /// that a change builds one line and leaves the others alone.
  final _views = <String, LineView>{};
  WorkTeller? _teller;
  Words? _words;
  var _couldNotLoadOlder = false;

  Future<void> _loadOlder() async {
    setState(() => _couldNotLoadOlder = false);
    try {
      await widget.acts.handle.loadOlder();
    } on Trouble {
      if (mounted) setState(() => _couldNotLoadOlder = true);
    }
  }

  /// The beginning stays there when the rest cannot be read.
  void _readOutput(String stepId) => unawaited(
    widget.acts.handle.readOutput(stepId).onError<Trouble>((_, _) {}),
  );

  WorkTeller _tellerFor(BuildContext context) {
    final words = context.words;
    final showsThoughts = ref
        .watch(preferencesProvider)
        .showThoughts
        .watch(context);
    final last = _teller;
    if (last != null &&
        identical(words, _words) &&
        last.showsThoughts == showsThoughts) {
      return last;
    }
    _words = words;
    return _teller = WorkTeller(
      words,
      when: When.of(context),
      texts: widget.texts,
      showsThoughts: showsThoughts,
      onHelper: widget.acts.openHelper,
      onCutOutput: _readOutput,
    );
  }

  LineView _viewOf(String id) {
    final line = widget.lines[id];
    final last = _views[id];
    if (last != null && identical(last.line, line)) return last;
    return _views[id] = LineView(line);
  }

  /// What the user says in a talk that is written down here.
  String _hearing(BuildContext context) {
    final ongoing = ref.watch(talkDeskProvider).now.watch(context);
    return ongoing != null && ongoing.isIn(widget.acts.chat)
        ? ongoing.talk.state.watch(context).hearing
        : '';
  }

  @override
  Widget build(BuildContext context) {
    final handle = widget.acts.handle;
    final machine = widget.acts.machine;
    final timeline = handle.timeline.watch(context);
    final details = handle.details.watch(context);
    final chatId = details.ref?.chatId;
    final asks = machine.asks.watch(context);
    final needs = ref.watch(needsProvider).watch(context);
    final ids = widget.lines.update(
      timeline: timeline,
      details: details,
      asks: [
        for (final ask in asks)
          if (ask.chat.chatId == chatId) ask,
      ],
      lendings: [
        for (final need in needs)
          if (need case LendingNeed(:final lending)
              when lending.request.borrower.machineId == machine.id &&
                  chatId != null &&
                  lending.request.chatId == chatId)
            lending,
      ],
      suggestions: handle.suggestions.watch(context),
      couldNotLoadOlder: _couldNotLoadOlder,
      hearing: _hearing(context),
    );
    widget.texts.keepOnly(_liveTextsOf(timeline));
    if (_views.length > ids.length + 50) {
      final shown = ids.toSet();
      _views.removeWhere((id, _) => !shown.contains(id));
    }
    return ChatScope(
      acts: widget.acts,
      agent: details.agent,
      info: machine.info.watch(context),
      modelName: details.modelName,
      teller: _tellerFor(context),
      texts: widget.texts,
      pictures: ref.watch(preferencesProvider).webPictures.watch(context),
      child: FcLinks(
        onLink: widget.acts.openLink,
        child: NotificationListener<LoadOlderNotification>(
          onNotification: (_) {
            unawaited(_loadOlder());
            return true;
          },
          child: FcTranscript(
            ids: ids,
            itemBuilder: (context, id) => _viewOf(id),
            controller: widget.acts.scroll,
            gap: (above, below) => switch (widget.lines.gapOf(above, below)) {
              LineGap.small => FcSpace.x2,
              LineGap.medium => FcSpace.x4,
              LineGap.usual => FcSpace.x6,
            },
            countsAsNew: (id) => widget.lines[id].isNews,
            hasOlder: timeline.hasOlder && !_couldNotLoadOlder,
            onLoadOlder: () => unawaited(_loadOlder()),
            empty: widget.empty,
          ),
        ),
      ),
    );
  }

  /// Texts that can still grow, and those that have just ended.
  static Iterable<LiveText> _liveTextsOf(Timeline timeline) sync* {
    for (final (index, item) in timeline.items.reversed.indexed) {
      final isNew = index < 20;
      switch (item) {
        case AgentReply(:final live?) when isNew || !live.isDone:
          yield live;
        case Work(:final entries) when isNew || item.isRunning:
          for (final entry in entries) {
            if (entry case Thought(:final live?)) yield live;
          }
        case _:
      }
    }
  }
}
