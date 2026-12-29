import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/service_client.dart';
import 'access_policy.dart';
import 'channel_rules.dart';
import 'chat_origin.dart';
import 'outlets.dart';
import 'questions.dart';
import 'turn_watch.dart';
import 'work_guard.dart';

/// What all channels share.
final class ChannelEnvironment {
  const ChannelEnvironment({
    required this.runtime,
    required this.http,
    required this.clock,
    required this.random,
    required this.origins,
    required this.watch,
    required this.outlets,
    required this.questions,
    required this.guard,
    required this.partsWindow,
    required this.patience,
    required this.onChanged,
    required this.onConnected,
  });

  final ClawRuntime runtime;
  final ServiceClient http;
  final Clock clock;
  final Random random;
  final ChatOrigins origins;
  final TurnWatch watch;
  final Outlets outlets;
  final Questions questions;
  final WorkGuard guard;
  final Duration partsWindow;
  final Duration patience;
  final void Function() onChanged;
  final void Function(String channel) onConnected;

  /// What an adapter works with. [rules] are read when it asks, because they can
  /// change while it is connected.
  ChannelSetup setupWith(
    JsonMap settings,
    Map<String, String> secrets, {
    required ChannelRules Function() rules,
  }) => ChannelSetup(
    settings: settings,
    secrets: secrets,
    http: http,
    clock: clock,
    phrases: () => runtime.say,
    agentName: () => switch (rules().agentId) {
      null => runtime.agents.defaultAgent.name,
      final id => runtime.agents.find(id)?.name ?? '',
    },
    standingOf: (chat, sender) => standingOf(chat, sender, rules()),
    random: random,
  );
}
