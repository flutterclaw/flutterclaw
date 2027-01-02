import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import '../../api/catalog.dart';
import '../../api/model_trouble.dart';
import '../../api/principal.dart';
import '../../api/refusal.dart';
import '../../api/runtime.dart';
import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import '../shared/text.dart';
import '../skills/skill_fit.dart';
import 'answering_agent.dart';
import 'conversation_commands.dart';
import 'device_commands.dart';
import 'info_commands.dart';
import 'model_commands.dart';
import 'session_commands.dart';
import 'side_commands.dart';
import 'slash_command.dart';
import 'tool_commands.dart';

/// The slash commands of Hermes that make sense on a phone, under their Hermes
/// names, and every skill as a command of its own.
final class LocalCommands implements CommandService {
  LocalCommands(this._kernel);

  final Kernel _kernel;

  /// In the language of the user, which can change.
  List<SlashCommand> get _all {
    final say = _kernel.say;
    if (_made case (final made, final all) when identical(made, say)) {
      return all;
    }
    final all = _commands(say);
    _made = (say, all);
    return all;
  }

  (Phrases, List<SlashCommand>)? _made;

  List<SlashCommand> _commands(Phrases say) => [
    ...sessionCommands(say),
    ...conversationCommands(say),
    ...modelCommands(say),
    ...toolCommands(say),
    ...infoCommands(say),
    ...sideCommands(say),
    ...deviceCommands(say),
    SlashCommand(
      CommandInfo(
        name: 'help',
        description: say('Show the commands'),
        arguments: say('[command]'),
        category: 'Info',
        aliases: const ['commands'],
        isForOwnerInGroup: true,
      ),
      _help,
    ),
  ];

  SlashCommand? _find(String name) => _all
      .where(
        (command) =>
            command.info.name == name || command.info.aliases.contains(name),
      )
      .firstOrNull;

  @override
  List<CommandInfo> commandsFor(Principal principal, {String? agentId}) => [
    for (final command in _all)
      if (_isAllowed(command.info, principal)) command.info,
    ..._skillCommands(agentId).where((info) => _isAllowed(info, principal)),
  ];

  bool _isAllowed(CommandInfo info, Principal by) =>
      (info.surfaces.contains(by.surface) ||
          by.isOwnerInGroup && info.isForOwnerInGroup) &&
      (!info.needsOwner ||
          mayChangePhone(
            _kernel,
            by,
            alsoInMessenger: info.isForMessengerOwner,
          ));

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
            _find(name) != null) {
          continue;
        }
        infos[name] = CommandInfo(
          name: name,
          description: shorten(oneLine(skill.description), 200),
          arguments: _kernel.say('[what to do]'),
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
      name: parsed.name,
      arguments: parsed.arguments,
      by: by,
    );
    final command = _find(parsed.name);
    if (command == null) return _runSkill(call, parsed.name);
    if (!_isAllowed(command.info, by)) {
      return commandError(_refusalOf(command.info, call));
    }
    try {
      return await command.run(call);
    } on RuntimeRefusal catch (refusal) {
      return commandError(_explain(refusal, call.say));
    } on LlmException catch (error) {
      return commandError(modelTrouble(error, call.say));
    }
  }

  /// Why [CommandCall.by] may not use a command here.
  static String _refusalOf(CommandInfo info, CommandCall call) {
    final values = {'command': '/${call.name}'};
    final by = call.by;
    if (!info.surfaces.contains(by.surface)) {
      return call.say('{command} does not work here.', values);
    }
    if (!isOwnerInMessenger(by)) {
      return call.say(
        'Only the owner of this phone can use {command}.',
        values,
      );
    }
    // The owner has these in their chat at other times.
    return info.isForMessengerOwner
        ? call.say(
            'An agent is using an app on the phone with which it could write '
            'this for you. Until it has finished, {command} works only in the '
            'FlutterClaw app.',
            values,
          )
        : call.say('{command} works only in the FlutterClaw app.', values);
  }

  /// The details are in English, for developers, so they come last.
  static String _explain(RuntimeRefusal refusal, Phrases say) =>
      switch (refusal.reason) {
        RefusalReason.sessionBusy => say(
          'The agent is still working. Use /stop first.',
        ),
        RefusalReason.revisionConflict || RefusalReason.staleGeneration => say(
          'The chat has just changed. Try again.',
        ),
        RefusalReason.permissionDenied => say('You may not do that here.'),
        final reason => say('That did not work. Details: {details}', {
          'details': refusal.detail ?? reason.token,
        }),
      };

  /// Turns `/skill-name do this` into a prompt that carries the instructions
  /// of the skill.
  CommandOutcome _runSkill(CommandCall call, String name) {
    final skill = _kernel.skills
        .installed(call.agent.id)
        .where((skill) => normalizeCommandName(skill.name) == name)
        .firstOrNull;
    if (skill == null) return const CommandUnknown();
    // Whoever writes in a group decides about the task, not about the skill,
    // unless it is the owner.
    if (!const {
      Surface.app,
      Surface.client,
      Surface.directMessage,
    }.contains(call.by.rulesOf)) {
      return const CommandUnknown();
    }
    if (skill.isRevoked) {
      return commandError(
        call.say('The skill “{name}” is blocked: {reason}', {
          'name': skill.name,
          'reason': skill.warnings.first,
        }),
      );
    }
    if (!skill.isEnabled) {
      return commandError(
        call.say('The skill “{name}” is turned off.', {'name': skill.name}),
      );
    }
    if (skill.unavailableReason case final reason?) {
      return commandError(
        call.say('The skill “{name}” cannot work here: {reason}', {
          'name': skill.name,
          'reason': reason,
        }),
      );
    }
    final session = call.session;
    final canRun = canRunCommands(
      _kernel,
      call.agent.id,
      by: call.by,
      offered: _kernel.store.sessions.frame(session.id).toolNames,
    );
    final text = _kernel.promptSources.skillText(
      call.agent,
      skill.name,
      workspace: canRun ? session.workspace ?? call.agent.workspace : null,
    );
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
      notice: call.say('Using the skill “{name}”.', {'name': skill.name}),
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
      if (info == null) {
        return commandError(
          call.say('There is no command {command}.', {'command': '/$name'}),
        );
      }
      return CommandReply(
        [
          _usageOf(info),
          info.description,
          if (info.aliases.isNotEmpty)
            call.say('Also: {names}', {
              'names': info.aliases.map((alias) => '/$alias').join(', '),
            }),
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
            _titleOf(key, call.say),
            for (final info in value)
              '/${info.name}: ${shorten(info.description, 80)}',
          ].join('\n'),
      ].join('\n\n'),
    );
  }

  static String _titleOf(String category, Phrases say) => switch (category) {
    'Session' => say('Chat'),
    'Configuration' => say('Settings'),
    'Tools & Skills' => say('Tools and skills'),
    'Info' => say('Info'),
    'Skills' => say('Skills'),
    _ => category,
  };

  static String _usageOf(CommandInfo info) => info.arguments.isEmpty
      ? '/${info.name}'
      : '/${info.name} ${info.arguments}';
}
