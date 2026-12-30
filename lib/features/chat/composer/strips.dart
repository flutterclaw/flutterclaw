import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../local/this_phone.dart' show RunningCommand;
import '../../../words/words.dart';
import '../chat_acts.dart';
import '../views/command_controls.dart';

/// Messages that wait until the agent has finished.
class QueuedStrip extends StatelessWidget {
  const QueuedStrip(
    this.queued, {
    required this.isHeld,
    required this.acts,
    super.key,
  });

  final List<UserMessage> queued;
  final bool isHeld;
  final ChatActs acts;

  @override
  Widget build(BuildContext context) => FcQueueStrip(
    messages: [
      for (final message in queued)
        FcQueued(
          id: message.id,
          text: message.text,
          detail: message.files.isEmpty
              ? null
              : context.words.chatFilesCount(message.files.length),
        ),
    ],
    onEdit: acts.takeBack,
    onSendNow: acts.sendNow,
    onDelete: acts.discard,
    paused: isHeld,
    onResume: acts.goOn,
    onDiscard: () => acts.discardAll(queued),
  );
}

/// Other agents that work for this one at the moment.
class HelpersStrip extends StatelessWidget {
  const HelpersStrip(this.helpers, {required this.acts, super.key});

  final List<Helper> helpers;
  final ChatActs acts;

  @override
  Widget build(BuildContext context) => FcHelpersDock(
    label: context.words.chatHelpers(helpers.length),
    helpers: [
      for (final helper in helpers)
        FcHelper(id: helper.id, name: helper.goal, activity: helper.activity),
    ],
    onOpen: helpers.every((helper) => helper.chatId != null)
        ? (id) => acts.openHelper(
            helpers.firstWhere((helper) => helper.id == id).chatId!,
          )
        : null,
  );
}

/// A command that the user runs with `/sh`: one line, or what it prints with a
/// field where it takes an input.
class OwnCommandStrip extends StatelessWidget {
  const OwnCommandStrip(this.command, {required this.onStop, super.key});

  final RunningCommand command;
  final VoidCallback onStop;

  static const int _most = 60;

  /// The chat stays in sight above it.
  static const int _lines = 4;

  @override
  Widget build(BuildContext context) {
    if (command.takesInput) return CommandCard(command, lines: _lines);
    final words = context.words;
    final line = command.command.trim().split('\n').first.characters;
    return FcConnectionStrip(
      icon: FcIcon.command,
      busy: true,
      text: words.chatCommandRuns(
        line.length > _most ? '${line.take(_most)}…' : '$line',
      ),
      action: words.chatCommandStop,
      onAction: onStop,
    );
  }
}

/// What answers in the chat of [details], as far as the machine tells.
ModelOption? modelOf(ModelMenu menu, ChatDetails details) =>
    details.modelId == null && details.agent.model == null
    ? menu.usual
    : menu.find(
        details.modelId ?? details.agent.model,
        provider: details.modelId == null ? null : details.modelProvider,
      );

/// The name of the model as people know it. Null for the usual one of a machine
/// that does not say which that is.
String? modelNameOf(ModelMenu menu, ChatDetails details) =>
    modelOf(menu, details)?.name ??
    details.modelName ??
    details.modelId ??
    // The menu of the machine has not come yet.
    details.agent.model?.split('/').last;
