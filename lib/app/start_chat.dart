import 'package:fc_client/fc_client.dart';
import 'package:flutter/widgets.dart';

import 'navigation/app_navigator.dart';
import 'services/app_services.dart';
import 'state/preferences.dart';

/// Who answers when the user starts to write without choosing: the agent of the
/// last new chat, or the first one there is. Null before there is any agent.
AgentSummary? usualAgent(WidgetRef ref) =>
    usualAgentOf(ref.read(preferencesProvider), ref.read(fleetProvider));

/// The same for those who act without a page.
AgentSummary? usualAgentOf(Preferences preferences, Fleet fleet) {
  final chosen = preferences.machine.value;
  final machines = [
    for (final machine in fleet.machines.value)
      if (chosen == null || machine.id == chosen) machine,
  ];
  final all = [for (final machine in machines) ...machine.agents.all.value];
  for (final agent in all) {
    if ('${agent.machineId}/${agent.id}' == preferences.lastAgent.value) {
      return agent;
    }
  }
  // A machine that can be reached is the better choice.
  for (final machine in machines) {
    if (machine.link.value.isUp) {
      if (machine.agents.all.value.firstOrNull case final agent?) return agent;
    }
  }
  return all.firstOrNull;
}

/// Opens an empty chat with [agent], or with the usual one. The machine hears of
/// it with the first message.
///
/// With a [message], that is sent at once; [begun] is the beginning of one that
/// the user completes. The keyboard comes only when the user [isToWrite]: it
/// covers what the empty chat proposes.
void startChat(
  BuildContext context,
  WidgetRef ref, {
  AgentSummary? agent,
  ChatMessage? message,
  String? begun,
  bool isToWrite = false,
}) {
  final who = agent ?? usualAgent(ref);
  final machine = who == null
      ? null
      : ref.read(fleetProvider).find(who.machineId);
  if (who == null || machine == null) {
    context.cover(const WelcomeCover());
    return;
  }
  ref.read(preferencesProvider).lastAgent.value = '${who.machineId}/${who.id}';
  final chat = ChatRef.unborn(machineId: machine.id, agentId: who.id);
  if (message != null) {
    // What was sent arrives even without a handle.
    (machine.openChat(who.id, chat.chatId)..send(message)).close();
  } else if (begun != null) {
    machine.openChat(who.id, chat.chatId)
      ..saveDraft(ChatMessage(text: begun))
      ..close();
  }
  AppNavigator.of(context)
      .go(Destination.chats, [ChatSpot(chat, isToWrite: isToWrite)]);
}
