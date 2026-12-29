import 'dart:async';

import 'package:fc_client/fc_client.dart' show MachineKind;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/agent_look.dart';
import '../../app/look/machines.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import 'talk_desk.dart';
import 'talk_state.dart';
import 'talk_words.dart';

/// Around all pages: a conversation by voice that goes on stays in sight at the
/// top, and a tap on it opens its page again.
class TalkFrame extends ConsumerStatefulWidget {
  const TalkFrame({required this.navigator, required this.child, super.key});

  final AppNavigator navigator;
  final Widget child;

  @override
  ConsumerState<TalkFrame> createState() => _TalkFrameState();
}

class _TalkFrameState extends ConsumerState<TalkFrame> {
  late final TalkDesk _desk = ref.read(talkDeskProvider);
  late final List<StreamSubscription<Object?>> _news;

  /// The conversation that was small already. Pages keep the room for it from then
  /// on, so that none of them moves when it becomes large and small again.
  OngoingTalk? _wasSmall;

  @override
  void initState() {
    super.initState();
    _desk.appears();
    _news = [
      _desk.fallBacks.listen((_) {
        final pages = widget.navigator.state?.overlay?.context;
        if (!mounted || pages == null || !pages.mounted) return;
        showFcNotice(pages, context.words.talkPlain);
      }),
      // The page of the new chat goes along.
      _desk.moves.listen(
        (move) =>
            widget.navigator.rename(ChatSpot(move.from), ChatSpot(move.to)),
      ),
    ];
  }

  @override
  void dispose() {
    for (final subscription in _news) {
      unawaited(subscription.cancel());
    }
    _desk.disappears();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ongoing = _desk.now.watch(context);
    return ListenableBuilder(
      listenable: widget.navigator,
      builder: (context, child) {
        final isLarge = widget.navigator.place.covers.lastOrNull is TalkCover;
        final strip = isLarge ? null : ongoing;
        if (strip != null || ongoing == null) _wasSmall = strip;
        final strips = FcTopStrip(
          height: _wasSmall == null ? 0 : FcCallStrip.heightOf(context),
          strip: strip == null
              ? null
              : _TalkStrip(
                  strip,
                  onOpen: () => widget.navigator.cover(TalkCover(strip.chat)),
                  onEnd: _desk.end,
                ),
          child: child!,
        );
        // Where a keyboard goes after the last thing of a page.
        return FocusScope(child: strips);
      },
      child: widget.child,
    );
  }
}

class _TalkStrip extends ConsumerWidget {
  const _TalkStrip(this.ongoing, {required this.onOpen, required this.onEnd});

  final OngoingTalk ongoing;
  final VoidCallback onOpen;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final OngoingTalk(:talk, :machine, :asked) = ongoing;
    final state = talk.state.watch(context);
    final agent = talk.chat.details.watch(context).agent;
    final look = TalkLook.of(
      state,
      words,
      agent: agent.name,
      machine: machine.nameFor(words),
      isPhone: machine.kind == MachineKind.phone,
    );
    final phase = state.phase;
    return AgentTint(
      hue: hueOf(
        context,
        ref,
        machineId: asked.machineId,
        agentId: asked.agentId,
      ),
      child: FcCallStrip(
        state: look.state,
        title: agent.name,
        label: words.talkOngoing(agent.name),
        status: look.status,
        needsYou:
            state.ask != null ||
            phase is Resting && phase.reason == TalkRest.question,
        emoji: agent.emoji,
        level: levelOf(phase, ref.watch(speechProvider)),
        muted: state.isMuted,
        onMute: phase is Blocked || phase is Resting
            ? null
            : (muted) => talk.mute(isMuted: muted),
        // What is asked or did not work is explained on the page.
        onResume: switch (phase) {
          Resting(
            reason: TalkRest.quiet ||
                TalkRest.interrupted ||
                TalkRest.headphonesGone ||
                TalkRest.dropped,
          ) =>
            talk.tap,
          _ => null,
        },
        onOpen: onOpen,
        onEnd: onEnd,
      ),
    );
  }
}
