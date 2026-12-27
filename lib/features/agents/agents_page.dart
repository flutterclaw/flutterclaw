import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/agent_look.dart';
import '../../app/look/machines.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/parts/full_phone.dart';
import '../../app/parts/machine_switch.dart';
import '../../app/services/app_services.dart';
import '../../app/start_chat.dart';
import '../../app/state/link_mood.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'parts/agent_now.dart';
import 'parts/known_agent.dart';
import 'parts/large_text.dart';

/// The agents of all machines.
class AgentsPage extends ConsumerStatefulWidget {
  const AgentsPage({super.key});

  @override
  ConsumerState<AgentsPage> createState() => _AgentsPageState();
}

class _AgentsPageState extends ConsumerState<AgentsPage> {
  /// Tells what each agent works on, also at a routine.
  late final ChatFeed _chats = ref
      .read(fleetProvider)
      .chats(const ChatFilter(origins: {...ChatOrigin.values}));

  @override
  void dispose() {
    _chats.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final which = MachineSwitch.watch(context, ref);
    final isAlone = ref.watch(fleetProvider).machines.watch(context).length < 2;
    final hasPhone = which.machines.any(
      (machine) => machine.kind == MachineKind.phone,
    );
    return FcPage(
      title: words.appAgents,
      subtitle: which.subtitle,
      titleMenu: which.menu,
      largeTitle: true,
      grouped: true,
      leading: context.fc.isApple
          ? FcBarItem(
              id: 'settings',
              label: words.appSettings,
              icon: FcIcon.profile,
              onPressed: () => context.cover(const SettingsCover()),
            )
          : null,
      items: [
        if (!context.fc.isApple) ...[
          FcBarItem(
            id: 'search',
            label: words.appSearch,
            icon: FcIcon.search,
            onPressed: () => context.cover(const SearchCover()),
          ),
          FcBarItem(
            id: 'settings',
            label: words.appSettings,
            icon: FcIcon.profile,
            onPressed: () => context.cover(const SettingsCover()),
          ),
        ],
      ],
      primaryAction: hasPhone
          ? FcBarItem(
              id: 'new-agent',
              label: words.agentsNew,
              icon: FcIcon.add,
              onPressed: () => context.cover(const NewAgentCover()),
            )
          : null,
      onRefresh: () => Future.wait([
        _chats.refresh(),
        for (final machine in which.machines) machine.agents.refresh(),
      ]),
      slivers: [
        for (final machine in which.machines)
          _AgentsOf(
            key: ValueKey(machine.id),
            machine: machine,
            chats: _chats,
            isAlone: isAlone,
          ),
        SliverToBoxAdapter(
          child: FcSection(
            footer: isAlone ? words.agentsConnectMore : null,
            children: [
              FcRow(
                icon: FcIcon.connection,
                title: words.agentsConnect,
                onTap: () => context.cover(const AddMachineCover()),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _AgentsOf extends ConsumerWidget {
  const _AgentsOf({
    required this.machine,
    required this.chats,
    required this.isAlone,
    super.key,
  });

  final Machine machine;
  final ChatFeed chats;

  /// There is no other machine, so its name says nothing.
  final bool isAlone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final agents = KnownAgent.allOf(context, ref, machine);
    final mood = ref.watch(linkMoodProvider(machine.id)).watch(context);
    final isReachable = mood == LinkMood.fine || mood == LinkMood.brief;
    final help = _help(context, ref, mood);
    if (agents.isEmpty) {
      return SliverToBoxAdapter(
        child: FcSection(
          header: isAlone ? null : machine.nameIn(context),
          footer: help?.text,
          trailing: help?.button,
          children: [
            if (isReachable && machine.kind == MachineKind.phone)
              FcRow(
                icon: FcIcon.add,
                title: words.agentsFirst,
                subtitle: words.agentsFirstMore,
                onTap: () => context.cover(const NewAgentCover()),
              )
            else
              FcRow(
                icon: FcIcon.agents,
                title: isReachable ? words.agentsNone : words.agentsUnknown,
                enabled: false,
              ),
          ],
        ),
      );
    }
    return FcSliverSection(
      header: isAlone ? null : machine.nameIn(context),
      footer: help?.text,
      trailing: help?.button,
      itemCount: agents.length,
      itemBuilder: (context, index) => _AgentRow(
        key: ValueKey(agents[index].id),
        agent: agents[index],
        chats: chats,
        isReachable: isReachable,
      ),
    );
  }

  /// Why the agents of this machine do not answer, and what helps. Said once for
  /// all of them.
  ({String text, Widget? button})? _help(
    BuildContext context,
    WidgetRef ref,
    LinkMood mood,
  ) {
    final words = context.words;
    Widget button(String label, VoidCallback onPressed) => FcButton(
      label: label,
      kind: FcButtonKind.plain,
      size: FcButtonSize.small,
      onPressed: onPressed,
    );
    if (mood == LinkMood.fine) return null;
    if (mood == LinkMood.brief) {
      return (text: words.linkReconnecting, button: null);
    }
    if (machine.kind == MachineKind.phone) {
      final phone = ref.watch(thisPhoneProvider);
      return switch (phone.state.watch(context)) {
        PhoneReady() when phone.storage.data.watch(context).isFull => (
          text: words.linkPhoneCannotStore,
          button: button(
            words.linkLookAgain,
            () => unawaited(lookForSpace(context, phone.storage)),
          ),
        ),
        PhoneReady() => null,
        PhoneStarting() => (text: words.linkPhoneStarting, button: null),
        PhoneMovingIn() => (text: words.linkPhoneMovingIn, button: null),
        PhoneBroken(:final isStorageFull) => (
          text: isStorageFull ? words.linkPhoneFull : words.linkPhoneBroken,
          button: button(words.appTryAgain, phone.restart),
        ),
      };
    }
    final name = machine.nameIn(context);
    if (mood == LinkMood.offline) {
      return (text: words.agentsPhoneOffline, button: null);
    }
    if (machine.link.watch(context) case LinkBlocked(:final trouble)
        when const {
          TroubleKind.signInNeeded,
          TroubleKind.signedOut,
          TroubleKind.rejected,
        }.contains(trouble.kind)) {
      return (
        text: words.linkSignedOut(name),
        button: button(
          words.linkSignIn,
          () => context.cover(SignInAgainCover(machine.id)),
        ),
      );
    }
    return (
      text: words.linkGoneShort(name),
      button: button(
        words.linkFix,
        () => context.cover(SettingsCover([MachineSpot(machine.id)])),
      ),
    );
  }
}

class _AgentRow extends ConsumerWidget {
  const _AgentRow({
    required this.agent,
    required this.chats,
    required this.isReachable,
    super.key,
  });

  final KnownAgent agent;
  final ChatFeed chats;
  final bool isReachable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final spot = AgentSpot(agent.machineId, agent.id);
    final asks = agent.machine.asks.watch(context);
    return LiveBuilder(
      live: chats.state,
      select: (state) => AgentNow.of(
        machineId: agent.machineId,
        agentId: agent.id,
        chats: state.chats,
        asks: asks,
        isReachable: isReachable,
      ),
      builder: (context, now) => FcRow(
        leading: OrbOf(agent.summary, size: 44, state: now.orb),
        title: agent.name,
        subtitle: now.text(words) ?? agent.description,
        subtitleTone: now.tone,
        maxTitleLines: 2,
        maxSubtitleLines: linesFor(context, 2),
        selected: context.showsBeside(spot),
        onTap: () => context.open(spot),
        menu: [
          FcAction(
            label: words.appNewChat,
            icon: FcIcon.newChat,
            onSelected: () => startChat(context, ref, agent: agent.summary),
          ),
        ],
      ),
    );
  }
}
