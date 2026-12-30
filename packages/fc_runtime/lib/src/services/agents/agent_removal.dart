import 'package:fc_core/fc_core.dart';

import '../../api/principal.dart';
import '../../api/prompt.dart';
import '../../api/refusal.dart';
import '../../api/runtime.dart';
import '../../api/session.dart';
import '../../engine/parts.dart';
import '../../kernel/kernel.dart';
import '../../tools/terminal/background_jobs.dart';

/// Takes away everything that belongs to an agent or names it, except its
/// folder.
///
/// Whatever stayed would belong to the next agent with the same id.
final class AgentRemoval {
  const AgentRemoval(this._kernel);

  final Kernel _kernel;

  /// Can be repeated when it was interrupted. Nothing new may begin for the agent
  /// meanwhile.
  Future<void> run(String agentId) async {
    await _stopWork(agentId);
    // Routines first: they would start new conversations.
    for (final job in _kernel.cron.jobs(agentId: agentId)) {
      await _kernel.cron.delete(job.id);
    }
    for (final reminder in _kernel.cron.reminders(agentId: agentId)) {
      _kernel.cron.forgetReminder(reminder.id);
    }
    await _deleteSessions(agentId);
    for (final rule in _kernel.store.rules.all(agentId: agentId)) {
      _kernel.store.rules.remove(rule.id);
    }
    BackgroundJobs(_kernel).forgetAll(agentId);
    final storage = _kernel.storage;
    storage
        .readAll(agentKey(agentId, ''))
        .keys
        .forEach((key) => storage.write(key, null));
    final patch = _withoutAgent(agentId);
    if (patch.isNotEmpty) await _kernel.config.patch(patch);
  }

  /// Ends what the agent is doing, or refuses when that is not possible. All of it
  /// before anything is deleted: a chat in use cannot be, and the agent would stay
  /// without its routines.
  Future<void> _stopWork(String agentId) async {
    final sessions = _kernel.store.sessions;
    final held = switch (_kernel.prompts) {
      TurnHost(:final held) => held,
      _ => const <String>{},
    };
    for (final id in held) {
      if (sessions.find(id)?.agentId != agentId) continue;
      throw const RuntimeRefusal(
        RefusalReason.sessionBusy,
        detail: 'A chat of this agent is being summarized. Try again soon.',
      );
    }
    for (final session in sessions.withOpenAdmissions()) {
      if (session.agentId != agentId) continue;
      await _kernel.prompts.interrupt(
        session.id,
        reason: StopReason.sessionDeleted,
      );
    }
  }

  /// The settings that name the agent.
  JsonMap _withoutAgent(String agentId) {
    final servers = _entriesOf(_kernel.config.value('mcp_servers'));
    final channels = _entriesOf(_kernel.config.value('channels'));
    return _withoutEmpty({
      'mcp_servers': {
        for (final (name, server) in servers)
          if (server.strings('agents').contains(agentId))
            name: {
              // An empty list is nobody. Without a list all of them could use
              // the account of the server.
              'agents': [
                for (final id in server.strings('agents'))
                  if (id != agentId) id,
              ],
            },
      },
      'channels': _withoutEmpty({
        for (final (id, channel) in channels)
          id: _withoutEmpty({
            // Nobody answers there until the user chooses. Without a value it
            // would be the default agent, which may know things that are not
            // for these people.
            if (channel['agent'] == agentId) 'agent': '',
            'groups': {
              for (final (chat, group) in _entriesOf(channel['groups']))
                if (group['agent'] == agentId) chat: {'agent': ''},
            },
          }),
      }),
    });
  }

  static Iterable<(String, JsonMap)> _entriesOf(Object? section) sync* {
    for (final MapEntry(:key, :value)
        in (asJsonMap(section) ?? const {}).entries) {
      if (asJsonMap(value) case final entry?) yield (key, entry);
    }
  }

  static JsonMap _withoutEmpty(JsonMap map) => {
    for (final MapEntry(:key, :value) in map.entries)
      if (value is! Map<Object?, Object?> || value.isNotEmpty) key: value,
  };

  /// Deletes page by page. A chat may add a session meanwhile, so the end is
  /// an empty page and not the end of a list made before.
  Future<void> _deleteSessions(String agentId) async {
    final query = SessionQuery(
      agentId: agentId,
      archived: null,
      includeHidden: true,
      includeChildren: true,
    );
    final failed = <String, int>{};
    while (true) {
      final page = _kernel.sessions.list(query).sessions;
      if (page.isEmpty) return;
      for (final listed in page) {
        final session = _kernel.sessions.find(listed.id);
        if (session == null) continue;
        try {
          await _kernel.sessions.mutate(
            SessionMutation(
              sessionId: session.id,
              requestId: 'agent-delete-${session.id}-${session.generation}',
              change: const DeleteSession(),
              expectedGeneration: session.generation,
            ),
            by: Principal.owner,
          );
        } on RuntimeRefusal {
          // A turn that ended in between changes the generation. Not worth
          // more than a few tries: something else is wrong then.
          final count = failed.update(
            session.id,
            (count) => count + 1,
            ifAbsent: () => 1,
          );
          if (count >= 3) rethrow;
        }
      }
    }
  }
}
