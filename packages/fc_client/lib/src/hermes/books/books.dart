import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:logging/logging.dart';

import '../../api/agents.dart';
import '../../api/models.dart';
import '../../api/routines.dart';
import '../../api/skills.dart';
import '../../ports/memory.dart';
import '../line.dart';
import 'agent_book.dart';
import 'model_book.dart';
import 'routine_book.dart';
import 'skill_book.dart';

/// What a machine has besides chats.
///
/// Every book can come from the app, which then looks after it itself; the
/// others follow the server.
final class HermesBooks {
  HermesBooks({
    required HermesLine line,
    required ClientMemory memory,
    required Clock clock,
    required this._machineId,
    bool isOwn = false,
    AgentBook? agents,
    ModelBook? models,
    RoutineBook? routines,
    SkillBook? skills,
  }) {
    this.agents =
        agents ??
        HermesAgentBook(
          line: line,
          memory: memory,
          machineId: _machineId,
          isOwn: isOwn,
        );
    this.models =
        models ?? HermesModelBook(line: line, clock: clock, isOwn: isOwn);
    this.routines =
        routines ??
        HermesRoutineBook(
          line: line,
          machineId: _machineId,
          profiles: profiles,
        );
    this.skills = skills ?? HermesSkillBook(line);
  }

  static final Logger _log = Logger('fc.client.hermes.books');

  final String _machineId;
  late final AgentBook agents;
  late final ModelBook models;
  late final RoutineBook routines;
  late final SkillBook skills;

  /// The profiles of the server, at least the one that every server has.
  List<String> profiles() {
    final all = agents.all.value;
    return all.isEmpty
        ? const ['default']
        : [for (final agent in all) agent.id];
  }

  AgentSummary agent(String id) =>
      agents.all.value.where((agent) => agent.id == id).firstOrNull ??
      AgentSummary(machineId: _machineId, id: id, name: id);

  /// Everything may have changed while there was no connection.
  void connected() {
    for (final topic in const [
      ChangeTopic.cron,
      ChangeTopic.skills,
      ChangeTopic.models,
    ]) {
      changed(topic);
    }
  }

  void changed(ChangeTopic topic) {
    switch ((topic, routines, skills, models)) {
      case (ChangeTopic.cron, final HermesRoutineBook book, _, _):
        book.changed();
      case (ChangeTopic.skills, _, final HermesSkillBook book, _):
        book.changed();
      case (ChangeTopic.models, _, _, final HermesModelBook book):
        book.invalidate();
      default:
    }
  }

  Future<void> readAgents() async {
    try {
      await agents.refresh();
    } on Object catch (error) {
      _log.info('Could not read the agents: ${error.runtimeType}');
    }
  }

  void close() {
    if (routines case final HermesRoutineBook book) book.close();
    if (skills case final HermesSkillBook book) book.close();
  }
}
