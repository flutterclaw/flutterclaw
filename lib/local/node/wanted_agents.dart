import 'dart:async';

import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../api/agents.dart';

/// Tells in which chats the user asked for another agent, once the answer that
/// says so is complete.
final class WantedAgents {
  final StreamController<AgentWanted> _wanted = StreamController.broadcast();
  StreamSubscription<AgentWanted>? _events;

  Stream<AgentWanted> get changes => _wanted.stream;

  Future<void> follow(NodeIsolate node) async {
    await stop();
    _events = node
        .watch(_wantedIn)
        .listen(
          _wanted.add,
          // The agent ended, which `ThisPhone.state` tells.
          onError: (Object _) {},
        );
  }

  Future<void> stop() async {
    final events = _events;
    _events = null;
    await events?.cancel();
  }

  void close() {
    unawaited(stop());
    unawaited(_wanted.close());
  }

  static Stream<AgentWanted> _wantedIn(LocalNode node) =>
      wantedIn(node.runtime.events);

  /// Of a turn that did not come to its end nothing is told: the user stopped
  /// it, and stays.
  static Stream<AgentWanted> wantedIn(Stream<RuntimeEvent> events) async* {
    final byTurn = <String, String>{};
    await for (final event in events) {
      switch (event) {
        case ToolCompleted(:final turnId, :final result):
          if (result.data[answersNext] case final String agentId) {
            byTurn[turnId] = agentId;
          }
        case TurnCompleted(:final turnId, :final sessionId, :final status):
          final agentId = byTurn.remove(turnId);
          if (agentId != null && status == TurnStatus.complete) {
            yield (chatId: sessionId, agentId: agentId);
          }
        default:
      }
    }
  }
}
