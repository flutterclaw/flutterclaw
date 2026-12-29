import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/stand_ins.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import '../agents/parts/changes.dart';
import 'model_words.dart';

/// Offers to let the agents with another model of their own use [next], the new
/// default, as well. Returns those that shall.
///
/// Whose account is gone cannot answer with its own model, so that nobody has to
/// be asked about it.
Future<List<AgentProfile>> agentsToFollow(
  BuildContext context,
  ThisPhone phone,
  ModelRef next,
) async {
  final connected = {
    for (final account in phone.accounts.all.value)
      if (account.isConfigured) account.id,
  };
  final apart = [
    for (final agent in phone.agents.all.value)
      if (agent.model case final own? when own != next) agent,
  ];
  final lost = [
    for (final agent in apart)
      if (!connected.contains(agent.model!.provider)) agent,
  ];
  final others = [
    for (final agent in apart)
      if (!lost.contains(agent)) agent,
  ];
  if (others.isEmpty) return lost;
  final info = await _infoOf(phone.accounts, next);
  if (!context.mounted) return lost;
  final words = context.words;
  final isForAll = await showFcConfirm(
    context,
    title: words.accountsForAll(words.modelTitle(next, info)),
    message: words.accountsForAllText(
      words.row([for (final agent in others) agent.name]),
    ),
    confirm: words.accountsForAllYes,
    cancel: words.accountsForAllNo,
  );
  return isForAll ? apart : lost;
}

Future<ModelInfo?> _infoOf(Accounts accounts, ModelRef model) async {
  try {
    final all = await accounts.modelsOf(model.provider);
    return all.where((info) => info.ref == model).firstOrNull;
  } on Exception {
    // Its id is enough to ask with.
    return null;
  }
}

extension Following on PhoneAgents {
  /// Lets [agents] use the default model, which is [next].
  Future<void> follow(List<AgentProfile> agents, ModelRef next) async {
    for (final agent in agents) {
      await change(
        agent.id,
        (now) => now.copyWith(
          model: null,
          fallbacks: fallbacksWithout(now.fallbacks, next),
        ),
      );
    }
  }

  /// Gives [agents] the models back that they had before [follow]. Whoever has
  /// got another one since then, or is gone, stays as they are.
  Future<void> unfollow(List<AgentProfile> agents) async {
    final following = {
      for (final agent in all.value)
        if (agent.model == null) agent.id,
    };
    for (final agent in agents) {
      if (!following.contains(agent.id)) continue;
      await change(
        agent.id,
        (now) => now.copyWith(model: agent.model, fallbacks: agent.fallbacks),
      );
    }
  }
}
