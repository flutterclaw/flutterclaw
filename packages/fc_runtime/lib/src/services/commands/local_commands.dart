import 'package:fc_llm/fc_llm.dart';

import '../../api/catalog.dart';
import '../../api/principal.dart';
import '../../api/refusal.dart';
import '../../api/runtime.dart';
import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import '../shared/text.dart';
import 'conversation_commands.dart';
import 'info_commands.dart';
import 'model_commands.dart';
import 'session_commands.dart';
import 'slash_command.dart';
import 'tool_commands.dart';

/// The slash commands of Hermes that make sense on a phone, under their Hermes
/// names, and every skill as a command of its own.
final class LocalCommands implements CommandService {
  LocalCommands(this._kernel);

  final Kernel _kernel;

  late final List<SlashCommand> _all = [
    ...sessionCommands,
    ...conversationCommands,
    ...modelCommands,
    ...toolCommands,
    ...infoCommands,
    SlashCommand(
      const CommandInfo(
        name: 'help',
        description: 'Show the commands',
        arguments: '[command]',
        category: 'Info',
        aliases: ['commands'],
      ),
      _help,
    ),
  ];

  late final Map<String, SlashCommand> _byName = {
    for (final command in _all) ...{
      command.info.name: command,
      for (final alias in command.info.aliases) alias: command,
    },
  };

  @override
  List<CommandInfo> commandsFor(Principal principal, {String? agentId}) => [
    for (final command in _all)
      if (_isAllowed(command.info, principal)) command.info,
    ..._skillCommands(agentId).where((info) => _isAllowed(info, principal)),
  ];

  static bool _isAllowed(CommandInfo info, Principal by) =>
      info.surfaces.contains(by.surface) &&
      (!info.needsOwner || by.canAdminister);

  /// Built-in commands win over a skill of the same name.
  Iterable<CommandInfo> _skillCommands(String? agentId) {
    final infos = <String, CommandInfo>{};
    final agents = agentId == null
        ? _kernel.agents.all
        : [requireAgent(_kernel, agentId)];
    for (final agent in agents) {
      for (final skill in _kernel.skills.installed(agent.id)) {
        final name = normalizeCommandName(skill.name);
        if (!skill.isEnabled ||
            skill.unavailableReason != null ||
            _byName.containsKey(name)) {
          continue;
        }
        infos[name] = CommandInfo(
          name: name,
          description: shorten(oneLine(skill.description), 200),
          arguments: '[instructions]',
          category: 'Skills',
        );
      }
    }
    return infos.values;
  }

  @override
  Future<CommandOutcome> run(
    String sessionId,
    String line, {
    required Principal by,
    String? requestId,
  }) {
    if (requestId == null) return _run(sessionId, line, by);
    final key = (by.id, sessionId, requestId);
    if (_recent[key] case final outcome?) return outcome;
    if (_recent.length >= _maxRecent) _recent.remove(_recent.keys.first);
    final outcome = _recent[key] = _run(sessionId, line, by);
    // A command that failed may be tried again.
    outcome.then<void>((_) {}, onError: (_) => _recent.remove(key)).ignore();
    return outcome;
  }

  /// Outcomes by principal, session and request id, the oldest first.
  final Map<(String, String, String), Future<CommandOutcome>> _recent = {};
  static const int _maxRecent = 64;

  Future<CommandOutcome> _run(
    String sessionId,
    String line,
    Principal by,
  ) async {
    final parsed = parseCommandLine(line);
    if (parsed == null) return const CommandUnknown();
    final session =
        _kernel.sessions.find(_kernel.sessions.resolve(sessionId)) ??
        (throw notFound('session_id', 'There is no such conversation.'));
    final call = CommandCall(
      kernel: _kernel,
      session: session,
      agent: requireAgent(_kernel, session.agentId),
      arguments: parsed.arguments,
      by: by,
    );
    final command = _byName[parsed.name];
    if (command == null) return _runSkill(call, parsed.name);
    if (!_isAllowed(command.info, by)) {
      return commandError(
        command.info.surfaces.contains(by.surface)
            ? 'Only the owner of this phone can use /${parsed.name}.'
            : '/${parsed.name} does not work here.',
      );
    }
    try {
      return await command.run(call);
    } on RuntimeRefusal catch (refusal) {
      return commandError(_explain(refusal));
    } on LlmException catch (error) {
      return commandError(error.message);
    }
  }

  static String _explain(RuntimeRefusal refusal) =>
      refusal.detail ??
      switch (refusal.reason) {
        RefusalReason.sessionBusy =>
          'The assistant is still working. Use /stop first.',
        RefusalReason.revisionConflict || RefusalReason.staleGeneration =>
          'The conversation has just changed. Try again.',
        RefusalReason.permissionDenied => 'You may not do that here.',
        final reason => 'That did not work (${reason.token}).',
      };

  /// Turns `/skill-name do this` into a prompt that carries the instructions
  /// of the skill.
  CommandOutcome _runSkill(CommandCall call, String name) {
    final skill = _kernel.skills
        .installed(call.agent.id)
        .where((skill) => normalizeCommandName(skill.name) == name)
        .firstOrNull;
    if (skill == null) return const CommandUnknown();
    // Whoever writes in a group decides about the task, not about the skill.
    if (!const {
      Surface.app,
      Surface.client,
      Surface.directMessage,
    }.contains(call.by.surface)) {
      return const CommandUnknown();
    }
    if (!skill.isEnabled) {
      return commandError('The skill "${skill.name}" is turned off.');
    }
    if (skill.unavailableReason case final reason?) {
      return commandError(
        'The skill "${skill.name}" cannot work here: $reason',
      );
    }
    final text = _kernel.promptSources.skillText(call.agent, skill.name);
    if (text == null) return const CommandUnknown();
    return CommandPrompt(
      [
        '[IMPORTANT: The user has invoked the "${skill.name}" skill, '
            'indicating they want you to follow its instructions. The full '
            'skill content is loaded below.]',
        text,
        if (call.arguments.isNotEmpty)
          'The user wrote with it: ${call.arguments}',
      ].join('\n\n'),
      display: call.arguments.isEmpty
          ? '/${skill.name}'
          : '/${skill.name} ${call.arguments}',
      notice: 'Using the skill "${skill.name}".',
    );
  }

  Future<CommandOutcome> _help(CommandCall call) async {
    final infos = commandsFor(call.by, agentId: call.agent.id);
    if (call.arguments.isNotEmpty) {
      final name = normalizeCommandName(
        call.arguments.replaceFirst(RegExp('^/'), ''),
      );
      final info = infos
          .where((info) => info.name == name || info.aliases.contains(name))
          .firstOrNull;
      if (info == null) return commandError('There is no command "/$name".');
      return CommandReply(
        [
          _usageOf(info),
          info.description,
          if (info.aliases.isNotEmpty)
            'Also: ${info.aliases.map((alias) => '/$alias').join(', ')}',
        ].join('\n'),
      );
    }
    final categories = <String, List<CommandInfo>>{};
    for (final info in infos) {
      categories.putIfAbsent(info.category, () => []).add(info);
    }
    return CommandReply(
      [
        for (final MapEntry(:key, :value) in categories.entries)
          [
            key,
            for (final info in value)
              '/${info.name}: ${shorten(info.description, 80)}',
          ].join('\n'),
      ].join('\n\n'),
    );
  }

  static String _usageOf(CommandInfo info) => info.arguments.isEmpty
      ? '/${info.name}'
      : '/${info.name} ${info.arguments}';
}
