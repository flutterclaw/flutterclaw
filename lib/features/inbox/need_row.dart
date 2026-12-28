import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/agent_look.dart';
import '../../app/look/abilities.dart';
import '../../app/look/asks.dart';
import '../../app/look/deeds.dart';
import '../../app/look/machines.dart';
import '../../app/needs_you.dart';
import '../../app/parts/lend_card.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import '../chats/chat_row.dart';
import 'sender_card.dart';

/// A request in one or two lines. A tap opens it.
class NeedRow extends ConsumerWidget {
  const NeedRow(
    this.need, {
    required this.onTap,
    this.isLast = false,
    super.key,
  });

  final Need need;
  final VoidCallback onTap;

  /// Whether no other request of this kind follows.
  final bool isLast;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final (leading, who) = switch (need) {
      AskNeed(:final ask) => _ofAsk(context, ref, ask),
      LendingNeed(:final lending) => (
        const NeedSign(FcIcon.phone),
        ref
            .watch(fleetProvider)
            .find(lending.request.borrower.machineId)
            ?.nameIn(context),
      ),
      SignInNeed() => (const NeedSign(FcIcon.computer), null),
      PairingNeed() => (const NeedSign(FcIcon.phone), null),
      HelperNeed() => (const NeedSign(FcIcon.connection), null),
      SenderNeed(:final request) => (
        const NeedSign(FcIcon.message),
        channelName(
          ref.watch(thisPhoneProvider).channels.all.watch(context),
          request.channel,
        ),
      ),
    };
    return FcPlainRow(
      leading: leading,
      title: needTitle(context, ref, need),
      maxTitleLines: 2,
      // The time stands here and not at the end, because the title needs the
      // whole width to say who wants what.
      subtitle: switch ((who, need.since)) {
        (final who?, final at?) => words.inboxFrom(
          who,
          When.of(context).inList(at),
        ),
        (null, final at?) => When.of(context).inList(at),
        (_, null) => who,
      },
      last: isLast,
      onTap: onTap,
    );
  }

  (Widget, String?) _ofAsk(BuildContext context, WidgetRef ref, Ask ask) {
    final fleet = ref.watch(fleetProvider);
    final machine = fleet.find(ask.chat.machineId);
    // It was removed at this moment.
    if (machine == null) return (const NeedSign(FcIcon.approval), null);
    final agent = agentOf(context, machine, ask.chat.agentId);
    return (
      OrbOf(agent, isLabeled: true, state: OrbState.needsYou),
      ask is QuestionAsk
          ? context.words.inboxAgentOn(agent.name, machine.nameWithin(context))
          : machine.nameIn(context),
    );
  }
}

/// Who wants what, in one sentence. Only for use while building.
String needTitle(BuildContext context, WidgetRef ref, Need need) {
  final words = context.words;
  switch (need) {
    case AskNeed(:final ask):
      final machine = ref.watch(fleetProvider).find(ask.chat.machineId);
      final agent = machine == null
          ? ask.chat.agentId
          : agentOf(context, machine, ask.chat.agentId).name;
      return whatIsAsked(words, agent, ask);
    case LendingNeed(:final lending):
      return words.wants(
        borrowerName(context, ref, lending.request.borrower),
        lending.request.action.deed,
      );
    case SignInNeed(:final request):
      return request.browser.isEmpty
          ? words.inboxSignInUnknown
          : words.inboxSignIn(words.revealed(request.browser));
    case PairingNeed(:final request):
      return request.role == 'node'
          ? words.inboxPairingNode(words.revealed(request.label))
          : words.inboxPairing(words.revealed(request.label));
    case HelperNeed(:final helper):
      return helper.commands.isEmpty
          ? words.inboxHelperAsks(words.revealed(helper.name))
          : words.inboxHelperAsksMore(words.revealed(helper.name));
    case SenderNeed(:final request):
      return senderTitle(words, request);
  }
}

/// Stands where others have an orb.
class NeedSign extends StatelessWidget {
  const NeedSign(this.icon, {this.tone = FcTone.needsYou, super.key});

  final FcIcon icon;
  final FcTone tone;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors.tone(tone);
    return SizedBox.square(
      dimension: ChatFace.size,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: colors.container,
          shape: const CircleBorder(),
        ),
        child: Center(
          child: FcIconView(icon, size: ChatFace.size / 2, color: colors.ink),
        ),
      ),
    );
  }
}
