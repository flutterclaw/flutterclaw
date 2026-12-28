import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../words/words.dart';
import 'navigation/app_navigator.dart';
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
    final waiting = ref.watch(needsProvider).watch(context).length;
    final destinations = [
      for (final destination in Destination.values)
        if (hasSearch || destination != Destination.search) destination,
    ];
    return FcShell(
      destinations: [
        for (final destination in destinations)
          switch (destination) {
            Destination.chats => FcDestination(
              id: destination.name,
              label: words.appChats,
              icon: FcIcon.chats,
            ),
            Destination.inbox => FcDestination(
              id: destination.name,
              label: words.appInbox,
              icon: FcIcon.inbox,
              badge: waiting,
              badgeLabel: words.appInboxBadge(waiting),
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
                  ? _DestinationView(destination)
                  : const SizedBox.shrink(),
            ),
        ],
      ),
    );
  }
}

class _DestinationView extends ConsumerWidget {
  const _DestinationView(this.destination);

  final Destination destination;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final navigator = AppNavigator.watch(context);
    final trail = navigator.place.trailOf(destination);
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
      empty: _NothingOpen(
        switch (destination) {
          Destination.chats => words.appNothingOpenChats,
          Destination.inbox => words.appNothingOpenInbox,
          Destination.routines => words.appNothingOpenRoutines,
          Destination.agents => words.appNothingOpenAgents,
          Destination.search => words.appNothingOpenSearch,
        },
        switch (destination) {
          Destination.chats => FcIcon.chats,
          Destination.inbox => FcIcon.inbox,
          Destination.routines => FcIcon.routines,
          Destination.agents => FcIcon.agents,
          Destination.search => FcIcon.search,
        },
        // The same ground as the list next to it.
        grouped: switch (destination) {
          Destination.chats || Destination.inbox => false,
          Destination.routines ||
          Destination.agents ||
          Destination.search => true,
        },
      ),
      onBack: () => navigator.place = navigator.place.closed(
        Standing.inDestination(destination, trail.length),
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
    return FcPanes(
      list: pageOfCover(cover),
      details: [
        for (final (depth, spot) in cover.trail.indexed)
          StandingScope(
            key: navigator.keyOf(spot),
            standing: Standing.inCover(index, depth + 1),
            child: pageOf(spot),
          ),
      ],
      empty: _NothingOpen(
        context.words.appNothingOpenSettings,
        FcIcon.settings,
        grouped: true,
      ),
      onBack: () => navigator.place = navigator.place.closed(
        Standing.inCover(index, cover.trail.length),
      ),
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
