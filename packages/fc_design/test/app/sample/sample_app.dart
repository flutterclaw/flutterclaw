import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import 'agents.dart';
import 'chat.dart';
import 'chats.dart';
import 'inbox.dart';
import 'routines.dart';
import 'settings.dart';

/// A made-up app with the four destinations, to judge whole screens and to test
/// how the shell, the pages and the panes work together.
class SampleApp extends StatefulWidget {
  const SampleApp({
    this.start = 'chats',
    this.chat,
    this.agent,
    this.running = false,
    this.inspector = false,
    super.key,
  });

  final String start;

  /// The open chat, by its index.
  final int? chat;

  /// The open agent, by its index.
  final int? agent;

  /// Shows a task above the tab bar.
  final bool running;
  final bool inspector;

  @override
  State<SampleApp> createState() => SampleAppState();
}

class SampleAppState extends State<SampleApp> {
  late String place = widget.start;
  late int? chat = widget.chat;
  late int? agent = widget.agent;
  int reselects = 0;

  void go(String id) => setState(() => place = id);

  @override
  Widget build(BuildContext context) {
    final apple = context.fc.isApple;
    final places = [
      const FcDestination(id: 'chats', label: 'Chats', icon: FcIcon.chats),
      const FcDestination(
        id: 'inbox',
        label: 'Inbox',
        icon: FcIcon.inbox,
        badge: 2,
        badgeLabel: '2 need you',
      ),
      const FcDestination(
        id: 'routines',
        label: 'Routines',
        icon: FcIcon.routines,
      ),
      const FcDestination(id: 'agents', label: 'Agents', icon: FcIcon.agents),
      if (apple)
        const FcDestination(
          id: 'search',
          label: 'Search',
          icon: FcIcon.search,
          isSearch: true,
        ),
    ];
    return FcShell(
      destinations: places,
      selected: place,
      onSelect: go,
      onReselect: (_) => setState(() => reselects++),
      sidebarHeader: FcBarItem(
        id: 'new',
        label: 'New chat',
        icon: FcIcon.newChat,
        onPressed: () {},
      ),
      sidebarFooter: FcBarItem(
        id: 'settings',
        label: 'Settings',
        icon: FcIcon.settings,
        onPressed: () {},
      ),
      accessory: widget.running
          ? FcAccessory(
              title: 'Molty is planning your trip',
              subtitle: 'Comparing trains · 1 min',
              icon: FcIcon.talk,
              onTap: () {},
              action: FcBarItem(
                id: 'stop',
                label: 'Stop',
                icon: FcIcon.stop,
                onPressed: () {},
              ),
            )
          : null,
      body: IndexedStack(
        index: places
            .indexWhere((to) => to.id == place)
            .clamp(0, places.length - 1),
        children: [
          FcPanes(
            list: ChatsScreen(
              selected: chat,
              onOpen: (index) => setState(() => chat = index),
            ),
            details: [
              if (chat case final index?)
                ChatScreen(sampleChats[index], key: ValueKey(index)),
            ],
            inspector: widget.inspector && chat != null
                ? const ChatDetailsScreen()
                : null,
            empty: const NoChatScreen(),
            onBack: () => setState(() => chat = null),
          ),
          const InboxScreen(),
          const RoutinesScreen(),
          FcPanes(
            list: AgentsScreen(
              selected: agent,
              onOpen: (index) => setState(() => agent = index),
            ),
            details: [if (agent != null) const AgentScreen()],
            empty: const NoAgentScreen(),
            onBack: () => setState(() => agent = null),
          ),
          if (apple) const SettingsScreen(),
        ],
      ),
    );
  }
}
