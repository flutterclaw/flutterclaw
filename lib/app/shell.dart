import 'package:fc_client/fc_client.dart' show ChatRef;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../features/accounts/account_facts.dart';
import '../features/chats/new_chat_bar.dart' show watchUsualAgent;
import '../features/services/asked_sign_in.dart';
import '../local/this_phone.dart' show BrokenChannel, McpSignIn;
import '../words/words.dart';
import 'navigation/app_navigator.dart';
import 'navigation/stand_in.dart';
import 'needs_you.dart';
import 'pages.dart';
import 'services/app_services.dart';
import 'start_chat.dart';
import 'state/live_watch.dart';

/// The destinations, each with its list and what was opened from it.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  /// A destination costs nothing until it is visited.
  final Set<Destination> _visited = {};

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final navigator = AppNavigator.watch(context);
    final hasSearch = context.fc.isApple;
    final here = switch (navigator.place.destination) {
      Destination.search when !hasSearch => Destination.chats,
      final destination => destination,
    };
    _visited.add(here);
    if (!FcPanes.isSplit(context) && navigator.place != navigator.chosenPlace) {
      // The window has one pane now. Nobody asked for what stood beside the list.
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => navigator.place = navigator.chosenPlace,
      );
    }
    final waiting = ref.watch(needsProvider).watch(context).length;
    final phone = ref.watch(thisPhoneProvider);
    final broken =
        phone.channels.all.watch(context).where((it) => it.isBroken).length +
        phone.accounts.all
            .watch(context)
            .where((it) => healthOf(it).needsUser)
            .length +
        phone.services.all
            .watch(context)
            .where((it) => it.isEnabled && it.signIn == McpSignIn.ended)
            .length;
    final destinations = [
      for (final destination in Destination.values)
        if (hasSearch || destination != Destination.search) destination,
    ];
    final shell = FcShell(
      destinations: [
        for (final destination in destinations)
          switch (destination) {
            Destination.chats => FcDestination(
              id: destination.name,
              label: words.appChats,
              icon: FcIcon.chats,
              badge: waiting,
              badgeLabel: words.appInboxBadge(waiting),
            ),
            Destination.server => FcDestination(
              id: destination.name,
              label: words.appConnect,
              icon: FcIcon.link,
              badge: broken,
              badgeLabel: words.appServerBadge(broken),
            ),
            Destination.routines => FcDestination(
              id: destination.name,
              label: words.appRoutines,
              icon: FcIcon.routines,
            ),
            Destination.agents => FcDestination(
              id: destination.name,
              label: words.appAgents,
              icon: FcIcon.agents,
            ),
            Destination.search => FcDestination(
              id: destination.name,
              label: words.appSearch,
              icon: FcIcon.search,
              isSearch: true,
            ),
          },
      ],
      selected: here.name,
      onSelect: (id) => navigator.select(Destination.values.byName(id)),
      onReselect: (_) {
        // Next to the list, what is open stays.
        if (!FcPanes.isSplit(context)) {
          navigator.place = navigator.place.at(here, const []);
        }
      },
      sidebarHeader: FcBarItem(
        id: 'new-chat',
        label: words.appNewChat,
        icon: FcIcon.newChat,
        onPressed: () => startChat(context, ref),
      ),
      sidebarFooter: FcBarItem(
        id: 'settings',
        label: words.appSettings,
        icon: FcIcon.settings,
        onPressed: () => navigator.cover(const SettingsCover()),
      ),
      body: IndexedStack(
        index: destinations.indexOf(here),
        children: [
          for (final destination in destinations)
            // What is not on the screen does not move.
            TickerMode(
              enabled: destination == here,
              child: _visited.contains(destination)
                  ? FcUnheard(
                      isUnheard: destination != here,
                      isPage: false,
                      child: _DestinationView(destination),
                    )
                  : const SizedBox.shrink(),
            ),
        ],
      ),
    );
    return AskedSignIn(child: shell);
  }
}

class _DestinationView extends ConsumerWidget {
  const _DestinationView(this.destination);

  final Destination destination;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final navigator = AppNavigator.watch(context);
    final place = FcPanes.isSplit(context)
        ? navigator.place
        : navigator.chosenPlace;
    final trail = place.trailOf(destination);
    final showsDetails = ref
        .watch(preferencesProvider)
        .showDetails
        .watch(context);
    return FcPanes(
      list: StandingScope(
        standing: Standing.inDestination(destination, 0),
        child: listOf(destination),
      ),
      details: [
        for (final (index, spot) in trail.indexed)
          StandingScope(
            key: navigator.keyOf(spot),
            standing: Standing.inDestination(destination, index + 1),
            child: pageOf(spot),
          ),
      ],
      inspector: switch (trail.lastOrNull) {
        ChatSpot(:final chat) when showsDetails => StandingScope(
          key: ValueKey(chat),
          standing: Standing.inDestination(destination, trail.length),
          child: pageOf(ChatDetailsSpot(chat)),
        ),
        _ => null,
      },
      empty: _Beside(destination),
      // Twice before the next picture closes two pages.
      onBack: () => navigator.place = navigator.place.closed(
        Standing.inDestination(
          destination,
          navigator.place.trailOf(destination).length,
        ),
      ),
    );
  }
}

/// Beside the list of [destination] while nothing was chosen from it: a new chat,
/// the messengers, the agent the user writes with, or how to choose.
class _Beside extends ConsumerWidget {
  const _Beside(this.destination);

  final Destination destination;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final agent = watchUsualAgent(context, ref);
    // The same ground as the list next to it.
    final grouped = switch (destination) {
      Destination.chats => false,
      Destination.server ||
      Destination.routines ||
      Destination.agents ||
      Destination.search => true,
    };
    return StandIn(
      from: Standing.inDestination(destination, 0),
      open: switch ((destination, agent)) {
        (Destination.chats, final agent?) => () => ChatSpot(
          ChatRef.unborn(machineId: agent.machineId, agentId: agent.id),
        ),
        (Destination.agents, final agent?) => () => AgentSpot(
          agent.machineId,
          agent.id,
        ),
        (Destination.server, _) => ChannelsSpot.new,
        _ => null,
      },
      grouped: grouped,
      nothing: _NothingOpen(
        switch (destination) {
          Destination.chats => words.appNothingOpenChats,
          Destination.server => words.appNothingOpenServer,
          Destination.routines => words.appNothingOpenRoutines,
          Destination.agents => words.appNothingOpenAgents,
          Destination.search => words.appNothingOpenSearch,
        },
        switch (destination) {
          Destination.chats => FcIcon.chats,
          Destination.server => FcIcon.link,
          Destination.routines => FcIcon.routines,
          Destination.agents => FcIcon.agents,
          Destination.search => FcIcon.search,
        },
        grouped: grouped,
      ),
    );
  }
}

/// A cover with what was opened inside of it.
class CoverView extends StatelessWidget {
  const CoverView({required this.cover, required this.index, super.key});

  final Cover cover;
  final int index;

  @override
  Widget build(BuildContext context) {
    if (cover is! SettingsCover) return pageOfCover(cover);
    final navigator = AppNavigator.of(context);
    final covers = navigator.chosenPlace.covers;
    // One that is on its way out has no place any more.
    final trail = FcPanes.isSplit(context) || index >= covers.length
        ? cover.trail
        : covers[index].trail;
    return FcPanes(
      list: pageOfCover(cover),
      details: [
        for (final (depth, spot) in trail.indexed)
          StandingScope(
            key: navigator.keyOf(spot),
            standing: Standing.inCover(index, depth + 1),
            child: pageOf(spot),
          ),
      ],
      empty: StandIn(
        from: Standing.inCover(index, 0),
        // The first row of the list.
        open: AccountsSpot.new,
        grouped: true,
        nothing: const SizedBox.shrink(),
      ),
      onBack: () {
        final covers = navigator.place.covers;
        if (index >= covers.length) return;
        navigator.place = navigator.place.closed(
          Standing.inCover(index, covers[index].trail.length),
        );
      },
    );
  }
}

class _NothingOpen extends StatelessWidget {
  const _NothingOpen(this.text, this.icon, {required this.grouped});

  final String text;
  final FcIcon icon;
  final bool grouped;

  @override
  Widget build(BuildContext context) => FcPage(
    title: '',
    grouped: grouped,
    child: Center(
      child: FcEmpty(icon: icon, title: text, isQuiet: true),
    ),
  );
}
