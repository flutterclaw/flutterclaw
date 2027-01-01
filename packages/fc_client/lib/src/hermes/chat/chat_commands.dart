import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../../api/chat.dart';
import '../../api/chat_handle.dart';
import '../../api/models.dart';
import '../../api/timeline.dart';
import '../../api/trouble.dart';
import '../../ports/outbox.dart';
import 'chat_settings.dart';
import 'command_line.dart';
import 'hermes_chat.dart';
import 'rewrite_actions.dart';
import 'side_requests.dart';
import 'turn_actions.dart';

/// Lines that start with a slash.
///
/// The machine runs most of them. Those that are about this chat on this screen
/// it leaves to the client.
final class ChatCommands {
  ChatCommands(this._chat, this._turns, this._rewrites, this._settings);

  final HermesChat _chat;
  final TurnActions _turns;
  final RewriteActions _rewrites;
  final ChatSettings _settings;

  /// What can follow `/queue` instead of a message.
  static final RegExp _aboutTheLine = RegExp(r'^(list|clear|resume|rm\s+\d+)$');

  /// What [run] does by itself or with a method of its own, and `/model`, which
  /// opens the menu of models in the app.
  static const Set<String> _own = {
    'new',
    'reset',
    'clear',
    'stop',
    'retry',
    'undo',
    'branch',
    'fork',
    'compress',
    'compact',
    'queue',
    'q',
    'steer',
    'model',
    'btw',
    'background',
    'bg',
  };

  String get _id => _chat.ref.chatId;

  Future<List<CommandOption>> options() async {
    final line = _chat.around.line;
    if (line.connection.state is! HermesConnected) return const [];
    final catalog = await line.attempt(
      () => line.gateway.catalog.commands(
        profile: _chat.ref.agentId,
        sessionId: _chat.ref.isUnborn ? null : _id,
      ),
    );
    return [
      for (final command in catalog.commands)
        CommandOption(
          name: CommandLine.bareName(command.name),
          description: command.description,
          argumentHint: command.argumentMode == null
              ? null
              : command.completions.isEmpty
              ? '<${command.argumentMode}>'
              : command.completions.take(4).join(' | '),
          category: command.category,
          aliases: [
            for (final MapEntry(:key, :value) in catalog.aliases.entries)
              if (value == command.name) CommandLine.bareName(key),
          ],
          isSkill: command.category?.toLowerCase().contains('skill') ?? false,
          worksHere:
              command.runsOnServer ||
              _own.contains(CommandLine.bareName(command.name)),
        ),
    ];
  }

  Future<CommandReply> run(String line) async {
    final (:name, :rest) = CommandLine.parse(line);
    if (SideRequests.kindOf(name) case final kind?) {
      return _askAside(kind, name, rest);
    }
    switch (name.toLowerCase()) {
      case 'new' || 'reset' || 'clear':
        return CommandOpensChat(
          ChatRef(
            machineId: _chat.ref.machineId,
            agentId: _chat.ref.agentId,
            chatId: '$unbornPrefix${newUuid()}',
          ),
        );
      case 'stop':
        await _turns.stop();
        await _turns.stopBackground();
      case 'retry':
        await _rewrites.regenerate();
      case 'undo':
        return CommandFillsComposer(await _rewrites.undo());
      case 'branch' || 'fork':
        return CommandOpensChat(await _rewrites.branch(null));
      case 'compress' || 'compact':
        await _settings.compact(focus: rest.isEmpty ? null : rest);
      case 'queue' || 'q' when rest.isNotEmpty && !_aboutTheLine.hasMatch(rest):
        _chat.say(_typed(rest), mode: SendMode.afterThis);
      case 'steer' when rest.isNotEmpty:
        _chat.say(_typed(rest));
      default:
        return _runThere(line.trim());
    }
    return const CommandDone();
  }

  /// A command is typed where the choice is seen, so the choice counts for it.
  ChatMessage _typed(String text) =>
      ChatMessage(text: text, isShared: _chat.isShared);

  /// Asks [text] beside the conversation, which goes on as if nobody had.
  CommandReply _askAside(SideKind kind, String name, String text) {
    if (text.isEmpty) return CommandFillsComposer('/$name ');
    final around = _chat.around;
    if (_chat.ref.isUnborn) {
      // The machine needs the chat for it.
      around.handovers.setCommand(
        _chat.say(ChatMessage(text: '/$name $text')).id,
      );
      return const CommandDone();
    }
    around.line.requireConnected();
    unawaited(around.sides.ask(_chat.ref, kind, text, items: _chat.itemsNow));
    _chat.view.showNow();
    return const CommandDone();
  }

  Future<CommandReply> _runThere(String line) async {
    final handovers = _chat.around.handovers;
    if (_chat.ref.isUnborn) {
      // It runs as soon as the machine has the chat.
      handovers.setCommand(_chat.say(ChatMessage(text: line)).id);
      return const CommandDone();
    }
    final result = await _chat.now(
      () => CommandLine.run(_chat.around.line, _id, line),
    );
    if (result.type == 'prefill') {
      return CommandFillsComposer(result.message ?? '');
    }
    _chat.showResult(result);
    if (result.prompt case final prompt?) {
      final said = _chat.say(_typed(result.display ?? prompt.text));
      handovers.setPrompt(said.id, prompt);
    } else if (result.type != 'exec') {
      throw const Trouble(TroubleKind.unsupported);
    }
    return const CommandDone();
  }
}
