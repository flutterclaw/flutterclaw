import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart' show FcIcon;
import 'package:flutter/foundation.dart';

import '../../words/words.dart';

/// Where chats came from, in the terms of people.
enum ChatSource {
  apps(FcIcon.phone, {ChatOrigin.app}),
  messengers(FcIcon.message, {ChatOrigin.channel}),
  terminal(FcIcon.terminal, {ChatOrigin.terminal}),

  /// Nobody started them. The list leaves them out unless they are asked for.
  agents(FcIcon.routines, {
    ChatOrigin.routine,
    ChatOrigin.helper,
    ChatOrigin.api,
  });

  const ChatSource(this.icon, this.origins);

  final FcIcon icon;
  final Set<ChatOrigin> origins;

  String nameIn(Words words) => switch (this) {
    apps => words.chatsFromApp,
    messengers => words.chatsFromMessengers,
    terminal => words.chatsFromTerminal,
    agents => words.chatsFromAgents,
  };
}

/// Which chats the user wants to see.
@immutable
final class ChatChoice {
  const ChatChoice({this.agent, this.source});

  /// Null for all agents.
  final AgentSummary? agent;

  /// Null for everything a person takes part in.
  final ChatSource? source;

  bool get isAll => agent == null && source == null;

  /// Opens the list. Without [machine] it has the chats of all of them.
  ChatFeed open(Fleet fleet, Machine? machine, {bool archived = false}) {
    final where = agent == null ? machine : fleet.find(agent!.machineId);
    final filter = ChatFilter(
      agentId: agent?.id,
      archived: archived,
      origins: source?.origins,
    );
    return where?.chats(filter) ?? fleet.chats(filter);
  }

  @override
  bool operator ==(Object other) =>
      other is ChatChoice &&
      other.agent?.machineId == agent?.machineId &&
      other.agent?.id == agent?.id &&
      other.source == source;

  @override
  int get hashCode => Object.hash(agent?.machineId, agent?.id, source);
}
