import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';
import '../chat_acts.dart';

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

/// What answers in the chat of [details], as far as the machine tells.
ModelOption? modelOf(ModelMenu menu, ChatDetails details) {
  final id = details.modelId ?? details.agent.model ?? menu.defaultId;
  if (id == null) return null;
  for (final option in menu.options) {
    if (option.id == id) return option;
  }
  // Agents may name a model without its provider.
  final ending = '/$id';
  for (final option in menu.options) {
    if (option.id.endsWith(ending)) return option;
  }
  return null;
}

/// The name of the model as people know it. Null for the usual one of a machine
/// that does not say which that is.
String? modelNameOf(ModelMenu menu, ChatDetails details) =>
    modelOf(menu, details)?.name ?? details.modelName ?? details.modelId;
