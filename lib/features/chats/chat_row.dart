import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/agent_look.dart';
import '../../app/look/asks.dart';
import '../../app/look/machines.dart';
import '../../app/look/origins.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/parts/mark.dart';
import '../../app/services/app_services.dart';
import '../../app/state/link_mood.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import 'chat_deeds.dart';

/// A chat in a list: who, what about, and what is going on right now.
class ChatRow extends ConsumerWidget {
  const ChatRow(
    this.chat, {
    required this.deeds,
    this.namesMachine = false,
    this.isLast = false,
    super.key,
  });

  final ChatSummary chat;
  final ChatDeeds deeds;

  /// Whether a header or nothing follows.
  final bool isLast;

  /// Says where it is, because the list mixes the chats of several machines.
  final bool namesMachine;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final machine = ref.watch(fleetProvider).find(chat.ref.machineId);
    // It was removed at this moment.
    if (machine == null) return const SizedBox.shrink();
    final agent = agentOf(context, machine, chat.ref.agentId);
    final title = chatTitle(words, chat);
    final ask = chat.needsAnswer ? _askOf(context, ref) : null;
    // An agent that nobody can reach is not known to be working.
    final works = chat.isRunning && !_isGone(_moodOf(context, ref, chat));
    final said = switch (chat) {
      ChatSummary(needsAnswer: true) =>
        ask == null ? words.chatsWaits : whatIsAsked(words, agent.name, ask),
      _ when works => words.appWorking(agent.name),
      // A chat without a name is called by its first words already.
      ChatSummary(:final preview) => preview == title ? agent.name : preview,
    };
    final spot = ChatSpot(chat.ref);
    final isSelected = context.showsBeside(spot);
    return FcSwipe(
      leading: deeds.swipesFromStart(chat),
      trailing: deeds.swipesFromEnd(chat),
      child: FcPlainRow(
        leading: ChatFace(chat, agent: agent, isSelected: isSelected),
        title: title,
        subtitle: _where(
          context,
          machine,
          said,
          isNow: chat.needsAnswer || works,
        ),
        subtitleTone: chat.needsAnswer ? FcTone.needsYou : null,
        subtitleIcon: ask is QuestionAsk ? FcIcon.question : null,
        maxSubtitleLines: _isLarge(context) ? 2 : 1,
        meta: switch (chat.lastActiveAt) {
          final at? => When.of(context).inList(at),
          null => null,
        },
        unread: chat.isUnread,
        badgeLabel: chat.isUnread ? words.chatsUnread : null,
        selected: isSelected,
        last: isLast,
        menu: deeds.menuOf(chat, row: context),
        onTap: () => context.open(spot),
      ),
    );
  }

  /// Rows grow with the text instead of cutting it off.
  static bool _isLarge(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(10) > 15;

  /// This phone goes without saying.
  String? _where(
    BuildContext context,
    Machine machine,
    String? said, {
    required bool isNow,
  }) {
    if (!namesMachine || machine.kind == MachineKind.phone) return said;
    final name = machine.nameIn(context);
    if (said == null) return name;
    // What happens now is short and must not be cut off by a name.
    return isNow
        ? context.words.chatsNowOnMachine(said, name)
        : context.words.chatsOnMachine(name, said);
  }

  Ask? _askOf(BuildContext context, WidgetRef ref) => ref
      .watch(fleetProvider)
      .asks
      .watch(context)
      .where((ask) => ask.chat == chat.ref)
      .firstOrNull;
}

LinkMood _moodOf(BuildContext context, WidgetRef ref, ChatSummary chat) =>
    ref.watch(linkMoodProvider(chat.ref.machineId)).watch(context);

bool _isGone(LinkMood mood) => switch (mood) {
  LinkMood.gone || LinkMood.offline || LinkMood.blocked => true,
  LinkMood.fine || LinkMood.brief => false,
};

/// The orb of the agent, with a sign in its corner when the chat was started
/// somewhere else than in an app.
class ChatFace extends ConsumerWidget {
  const ChatFace(
    this.chat, {
    required this.agent,
    this.isSelected = false,
    super.key,
  });

  static const double size = 40;

  final ChatSummary chat;
  final AgentSummary agent;
  final bool isSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isGone = _isGone(_moodOf(context, ref, chat));
    final orb = OrbOf(
      agent,
      isLabeled: true,
      state: switch (chat) {
        ChatSummary(needsAnswer: true) => OrbState.needsYou,
        _ when isGone => OrbState.off,
        ChatSummary(isRunning: true) => OrbState.working,
        _ => OrbState.idle,
      },
    );
    final words = context.words;
    final channel = originName(chat.channel ?? '');
    final sign = switch (chat.origin) {
      ChatOrigin.app => null,
      ChatOrigin.channel => Semantics(
        label: channel,
        child: Mark.channel(
          chat.channel?.toLowerCase() ?? '',
          name: channel,
          size: _sign,
        ),
      ),
      final origin => _Sign(origin.icon, label: words.origin(origin)),
    };
    if (sign == null) return orb;
    final colors = context.colors;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        orb,
        PositionedDirectional(
          end: -_edge * 2,
          bottom: -_edge * 2,
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: isSelected ? colors.accentContainer : colors.page,
              shape: context.fc.shape.rounded(_sign * 0.28 + _edge),
            ),
            child: Padding(padding: const EdgeInsets.all(_edge), child: sign),
          ),
        ),
      ],
    );
  }

  static const double _sign = 18;
  static const double _edge = 2;
}

class _Sign extends StatelessWidget {
  const _Sign(this.icon, {required this.label});

  final FcIcon icon;
  final String label;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: ChatFace._sign,
    child: DecoratedBox(
      decoration: ShapeDecoration(
        color: context.colors.fill,
        shape: context.fc.shape.rounded(ChatFace._sign * 0.28),
      ),
      child: Center(
        child: FcIconView(
          icon,
          size: 12,
          color: context.colors.text,
          label: label,
        ),
      ),
    ),
  );
}
