import '../adapter/channel_adapter.dart';
import 'discord_api.dart';
import 'discord_directory.dart';
import 'discord_events.dart';
import 'discord_history.dart';
import 'discord_identify_budget.dart';
import 'discord_replies.dart';

/// What outlives one connection.
final class DiscordContext {
  const DiscordContext({
    required this.setup,
    required this.api,
    required this.directory,
    required this.events,
    required this.history,
    required this.replies,
    required this.budget,
    required this.stepTimeout,
  });

  final ChannelSetup setup;
  final DiscordApi api;
  final DiscordDirectory directory;
  final DiscordEvents events;
  final DiscordHistory history;
  final DiscordReplies replies;
  final DiscordIdentifyBudget budget;

  /// How long Discord may take for each step until events come.
  final Duration stepTimeout;
}
