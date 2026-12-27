import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/look/machines.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/parts/agent_sheet.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import '../chats/chat_deeds.dart';
import 'chat_acts.dart';

/// The menus in the bar of a chat.
final class ChatMenus {
  const ChatMenus(this._context, this._ref, this._acts);

  final BuildContext _context;
  final WidgetRef _ref;
  final ChatActs _acts;

  /// More than this are easier to find in a list with a search.
  static const _most = 7;

  /// Who answers, while nobody has written anything. Only for a build: agents
  /// come and go.
  List<FcAction> agents(ValueChanged<AgentSummary> onAgent) {
    final words = _context.words;
    final chosen = _acts.handle.details.value.agent;
    final machines = _ref.watch(fleetProvider).machines.watch(_context);
    final all = [
      for (final machine in machines)
        for (final agent in machine.agents.all.watch(_context))
          (machine, agent),
    ];
    if (all.length < 2) return const [];
    bool isChosen(AgentSummary agent) =>
        agent.id == chosen.id && agent.machineId == chosen.machineId;
    void choose(AgentSummary agent) {
      if (!isChosen(agent)) onAgent(agent);
    }

    return [
      for (final (machine, agent) in all.take(_most))
        FcAction(
          label: agent.name,
          subtitle: machines.length == 1 ? null : machine.nameFor(words),
          selected: isChosen(agent),
          onSelected: () => choose(agent),
        ),
      if (all.length > _most)
        FcAction(
          label: words.chatSwitchOther,
          icon: FcIcon.agents,
          section: 1,
          onSelected: () => unawaited(() async {
            final agent = await showAgentSheet(_context, chosen: chosen);
            if (agent != null) choose(agent);
          }()),
        ),
    ];
  }

  List<FcAction> more(ChatDetails details) {
    final words = _context.words;
    final chat = details.ref;
    final isShown =
        FcPanes.showsInspector(_context) &&
        _ref.read(preferencesProvider).showDetails.value;
    return [
      FcAction(
        label: isShown ? words.chatHideDetails : words.chatAboutChat,
        icon: FcIcon.info,
        onSelected: _acts.openDetails,
      ),
      FcAction(
        label: words.chatFindOther,
        icon: FcIcon.search,
        onSelected: () => _context.fc.isApple
            ? AppNavigator.of(_context).select(Destination.search)
            : _context.cover(const SearchCover()),
      ),
      if (chat != null && _acts.can(Ability.renameChat))
        FcAction(
          label: words.appRename,
          icon: FcIcon.edit,
          section: 1,
          onSelected: () => ChatDeeds(
            _context,
            _ref,
          ).rename(ChatSummary(ref: chat, title: details.title)),
        ),
      if (_acts.can(Ability.export))
        FcAction(
          label: words.chatShare,
          icon: FcIcon.share,
          section: 1,
          onSelected: _acts.share,
        ),
    ];
  }
}
