import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/agent_look.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/needs_you.dart';
import '../../app/parts/agent_sheet.dart';
import '../../app/parts/home_bar.dart';
import '../../app/parts/link_line.dart';
import '../../app/parts/machine_switch.dart';
import '../../app/services/app_services.dart';
import '../../app/start_chat.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import '../welcome/welcome_step.dart' show blankAgent;
import 'chat_choice.dart';
import 'chat_deeds.dart';
import 'chat_feed_view.dart';
import 'chats_top.dart';
import 'new_chat_bar.dart';
import 'news_card.dart';
import 'suggestions_card.dart';

/// The chats of one machine or of all of them.
class ChatsPage extends ConsumerStatefulWidget {
  const ChatsPage({super.key});

  @override
  ConsumerState<ChatsPage> createState() => _ChatsPageState();
}

class _ChatsPageState extends ConsumerState<ChatsPage> {
  ChatChoice _choice = const ChatChoice();

  void _choose(ChatChoice choice) => setState(() => _choice = choice);

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final machines = MachineSwitch.watch(context, ref);
    final waiting = ref.watch(needsProvider).watch(context).length;
    final agents = [
      for (final machine in machines.machines)
        ...machine.agents.all.watch(context),
    ];
    // It was deleted, or belongs to a machine that is not shown any more.
    final choice =
        _choice.agent == null ||
            agents.any(
              (agent) =>
                  agent.id == _choice.agent!.id &&
                  agent.machineId == _choice.agent!.machineId,
            )
        ? _choice
        : ChatChoice(source: _choice.source);
    final preferences = ref.watch(preferencesProvider);
    // An archive cannot be asked for without loading it, so the button stays
    // once something was put there.
    final canSort =
        !choice.isAll ||
        agents.length > 1 ||
        ref.watch(fleetProvider).machines.watch(context).length > 1 ||
        preferences.flag(ChatDeeds.hasArchived, or: false).watch(context);
    return WithFeed(
      about: (machines.chosen, choice),
      open: () => choice.open(ref.read(fleetProvider), machines.chosen),
      builder: (context, feed) => LiveBuilder(
        live: feed.state,
        select: (state) => state.hasMore || state.chats.length > _handful,
        builder: (context, hasMany) {
          // The page beside the list has the place to write.
          final isSplit = FcPanes.isSplit(context);
          final bar = HomeBar.of(
            context,
            items: [
              if (isSplit && !FcLayout.of(context).navigation.isAtSide)
                FcBarItem(
                  id: 'new',
                  label: words.appNewChat,
                  icon: FcIcon.newChat,
                  onPressed: () => startChat(context, ref, agent: choice.agent),
                ),
              FcBarItem(
                id: 'inbox',
                label: words.appInbox,
                icon: FcIcon.inbox,
                badge: waiting,
                onPressed: () => context.open(const InboxSpot()),
              ),
              if (canSort || hasMany)
                FcBarItem(
                  id: 'filter',
                  label: words.chatsFilter,
                  icon: FcIcon.filter,
                  selected: !choice.isAll,
                  menu: _filter(choice, agents),
                ),
            ],
          );
          return FcPage(
            title: words.appChats,
            largeTitle: true,
            subtitle: machines.subtitle,
            titleMenu: machines.menu,
            leading: bar.leading,
            items: bar.items,
            onRefresh: () => refreshChats(context, feed),
            bottom: isSplit ? null : NewChatBar(agent: choice.agent),
            slivers: [
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const NeedsYouLine(),
                    LinkLine(machines.machines),
                    const NewsCard(),
                    const SuggestionsCard(),
                    ChoiceLine(choice, onChanged: _choose),
                  ],
                ),
              ),
              ChatsSliver(
                feed,
                machines: machines.machines,
                deeds: ChatDeeds(context, ref),
                empty: choice.isAll
                    ? const _NoChats()
                    : FcEmpty(
                        icon: FcIcon.filter,
                        title: words.chatsNoneFound,
                        text: words.chatsNoneFoundText,
                        action: words.chatsShowAll,
                        onAction: () => _choose(const ChatChoice()),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// Up to this many chats are found by looking, without a filter.
  static const int _handful = 6;

  /// More agents than this are chosen from a sheet.
  static const int _few = 8;

  List<FcAction> _filter(ChatChoice choice, List<AgentSummary> agents) {
    final words = context.words;
    ChatChoice of(AgentSummary? agent) =>
        ChatChoice(agent: agent, source: choice.source);
    ChatChoice from(ChatSource? source) =>
        ChatChoice(agent: choice.agent, source: source);
    FcAction entry(String label, ChatChoice next, {FcIcon? icon, int? at}) =>
        FcAction(
          label: label,
          icon: icon,
          section: at ?? 0,
          selected: choice == next,
          onSelected: () => _choose(next),
        );
    return [
      entry(words.chatsAll, const ChatChoice(), icon: FcIcon.chats),
      if (agents.length > _few)
        FcAction(
          label: words.chatsOfAgent,
          icon: FcIcon.agents,
          section: 1,
          selected: choice.agent != null,
          onSelected: () => _chooseAgent(choice),
        )
      else if (agents.length > 1)
        FcAction(
          label: words.chatsByAgent,
          icon: FcIcon.agents,
          section: 1,
          subtitle: choice.agent?.name,
          onSelected: null,
          children: [
            entry(words.chatsAllAgents, of(null)),
            for (final agent in agents) entry(agent.name, of(agent), at: 1),
          ],
        ),
      FcAction(
        label: words.chatsBySource,
        icon: FcIcon.apps,
        section: 1,
        subtitle: choice.source?.nameIn(words),
        onSelected: null,
        children: [
          entry(words.chatsAnySource, from(null)),
          for (final source in ChatSource.values)
            entry(source.nameIn(words), from(source), icon: source.icon, at: 1),
        ],
      ),
      FcAction(
        label: words.chatsArchived,
        icon: FcIcon.archive,
        section: 2,
        onSelected: () => context.open(const ArchivedChatsSpot()),
      ),
    ];
  }

  Future<void> _chooseAgent(ChatChoice choice) async {
    final shown = ref.read(preferencesProvider).machine.value;
    final agent = await showAgentSheet(
      context,
      chosen: choice.agent,
      where: (machine) => shown == null || machine.id == shown,
    );
    if (agent == null || !mounted) return;
    _choose(ChatChoice(agent: agent, source: choice.source));
  }
}

/// Before the first chat: the one thing that is missing, or an invitation to
/// write in the bar below.
class _NoChats extends ConsumerWidget {
  const _NoChats();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final agent = watchUsualAgent(context, ref);
    if (agent == null) {
      return FcEmpty(
        art: const AgentOrb(hue: AgentHue.wing, size: 96),
        title: words.chatsNoAgent,
        text: words.chatsNoAgentText,
        action: words.chatsNoAgentAction,
        onAction: () => context.cover(const WelcomeCover()),
      );
    }
    final phone = ref.watch(thisPhoneProvider);
    final isHere =
        ref.watch(fleetProvider).find(agent.machineId)?.kind ==
        MachineKind.phone;
    final hasModel =
        phone.accounts.models.watch(context).model != null ||
        phone.state.watch(context) is! PhoneReady;
    final art = OrbOf(agent, size: 96);
    if (isHere && !hasModel) {
      return FcEmpty(
        art: art,
        title: words.chatsNoAccount(agent.name),
        text: words.chatsNoAccountText(agent.name),
        action: words.chatsNoAccountAction,
        // Whoever looked around first has not named their assistant yet.
        onAction: () => context.cover(
          blankAgent(phone.agents.all.value) == null
              ? const AddAccountCover()
              : const WelcomeCover(),
        ),
      );
    }
    return FcEmpty(
      art: art,
      title: words.chatsEmpty,
      text: words.chatsEmptyText(agent.name),
    );
  }
}
