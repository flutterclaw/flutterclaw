import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_core/fc_core.dart' show revealed;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/look/asks.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/needs_you.dart';
import '../../app/parts/announce.dart';
import '../../app/parts/answering.dart';
import '../../app/parts/need_card.dart';
import '../../app/services/app_services.dart';
import '../../words/words.dart';
import 'ask_fate.dart';
import 'need_row.dart';

/// What waits for the user. One is open and can be answered, the others are one
/// line each, so that five requests are not a wall of buttons. The next one opens
/// when an answer is given.
class NeedsView extends ConsumerStatefulWidget {
  const NeedsView(this.needs, {super.key});

  final List<Need> needs;

  @override
  ConsumerState<NeedsView> createState() => _NeedsViewState();
}

class _NeedsViewState extends ConsumerState<NeedsView> {
  String? _open;

  /// What stands on the screen has just moved: another card took the place of the
  /// one that was answered, or a new request came above it. A tap that was meant
  /// for something else must not allow anything.
  Timer? _settling;

  final Set<AskFate> _asked = {};

  /// Whether the next card has just opened by itself. VoiceOver has lost its
  /// place then and is told what is there now.
  bool _hasOpened = false;

  /// Ids of those the user has answered on this page.
  final Set<String> _answered = {};

  @override
  void initState() {
    super.initState();
    _open = _inOrder(widget.needs).firstOrNull?.id;
  }

  /// Those who stand in front of another screen come first, because their
  /// request ends in a few minutes. The others by age.
  static List<Need> _inOrder(List<Need> needs) {
    bool isUrgent(Need need) => need is SignInNeed || need is PairingNeed;
    return [
      ...needs.where(isUrgent),
      ...needs.where((need) => !isUrgent(need)),
    ];
  }

  static int _placeIn(List<Need> needs, String? id) =>
      _inOrder(needs).indexWhere((need) => need.id == id);

  @override
  void didUpdateWidget(NeedsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final ids = {for (final need in widget.needs) need.id};
    for (final need in oldWidget.needs) {
      if (ids.contains(need.id)) continue;
      // Nobody has to be told what they just did.
      if (!_answered.remove(need.id)) unawaited(_tell(need));
    }
    final before = _placeIn(oldWidget.needs, _open);
    if (!ids.contains(_open)) {
      // The first one that comes is told as news.
      _hasOpened = _open != null && widget.needs.isNotEmpty;
      _open = widget.needs.isEmpty
          ? null
          : _inOrder(widget.needs)[before.clamp(0, widget.needs.length - 1)].id;
    } else if (_placeIn(widget.needs, _open) == before) {
      return;
    }
    _settling?.cancel();
    _settling = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _settling = null);
    });
  }

  @override
  void dispose() {
    _settling?.cancel();
    for (final asked in [..._asked]) {
      asked.stop();
    }
    super.dispose();
  }

  /// Says what became of a request that disappeared under the eyes of the user.
  Future<void> _tell(Need need) async {
    if (!_isLookedAt) return;
    final words = context.words;
    if (need is! AskNeed) {
      // The others are one line without buttons, and nobody was reading them.
      if (need.id != _open) return;
      // This is the middle of a frame.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) showFcNotice(context, words.askTooLate);
      });
      return;
    }
    final ask = need.ask;
    final machine = ref.read(fleetProvider).find(ask.chat.machineId);
    if (machine == null) return;
    final agents = machine.agents.all.value;
    final agent = agents.where((a) => a.id == ask.chat.agentId).firstOrNull;
    final title = whatIsAsked(words, agent?.name ?? ask.chat.agentId, ask);
    final fate = await _fateOf(machine, ask);
    if (!mounted) return;
    final said = switch (fate) {
      // Nobody else: it was answered here.
      AskAnswered(by: null) => null,
      AskAnswered(:final choice?, :final by?) => switch ((
        choice == ApprovalChoice.deny,
        by.isEmpty,
      )) {
        (true, true) => words.askDeniedElsewhere,
        (true, false) => words.askDeniedBy(revealed(by)),
        (false, true) => words.askAllowedElsewhere,
        (false, false) => words.askAllowedBy(revealed(by)),
      },
      AskAnswered() => words.askSettledElsewhere,
      AskOver(wasWithdrawn: true) => words.askWithdrawn,
      AskOver() => words.askExpired,
      _ => null,
    };
    if (said != null) {
      showFcNotice(context, words.inboxTitleBy(said, title));
    }
  }

  bool get _isLookedAt =>
      TickerMode.valuesOf(context).enabled &&
      switch (WidgetsBinding.instance.lifecycleState) {
        AppLifecycleState.resumed || null => true,
        _ => false,
      };

  Future<AskState?> _fateOf(Machine machine, Ask ask) async {
    // Its time was up. That needs no question to the machine.
    if (ask.expiresAt?.isAfter(ref.read(nowProvider)()) == false) {
      return const AskOver();
    }
    if (!machine.link.value.isUp) return null;
    final asked = AskFate(machine, ask);
    _asked.add(asked);
    final fate = await asked.found;
    _asked.remove(asked);
    return fate;
  }

  bool _onAnswering(Need need, Answering answering) {
    answering.isSent ? _answered.add(need.id) : _answered.remove(need.id);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final needs = _inOrder(widget.needs);
    if (_hasOpened) {
      _hasOpened = false;
      final open = needs.firstWhere((need) => need.id == _open);
      final title = needTitle(context, ref, open);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _isLookedAt) announceOnApple(context, title);
      });
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, need) in needs.indexed)
          if (need.id == _open)
            Padding(
              key: ValueKey(need.id),
              padding: const EdgeInsets.symmetric(
                horizontal: FcSpace.x4,
                vertical: FcSpace.x2,
              ),
              child: AbsorbPointer(
                absorbing: _settling != null,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    NotificationListener<Answering>(
                      onNotification: (answering) =>
                          _onAnswering(need, answering),
                      child: NeedCard(need),
                    ),
                    if (need case AskNeed(:final ask))
                      Align(
                        child: FcButton(
                          label: context.words.inboxOpenChat,
                          kind: FcButtonKind.plain,
                          size: FcButtonSize.small,
                          onPressed: () => context.open(ChatSpot(ask.chat)),
                        ),
                      ),
                  ],
                ),
              ),
            )
          else
            NeedRow(
              need,
              key: ValueKey(need.id),
              isLast: (needs.elementAtOrNull(index + 1)?.id ?? _open) == _open,
              onTap: () => setState(() => _open = need.id),
            ),
      ],
    );
  }
}
