import '../../app/parts/said.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';

/// What usually keeps a messenger from being connected. Everything else is said
/// with the details alone.
enum RefusalKind {
  telegramToken,
  telegramWebhook,
  telegramElsewhere,
  discordToken,
  discordIntent,
  slackToken,
  slackScopes,
  slackSocket,
  signalNumber,
  signalSignIn,
  signalAddress,
  other,
}

/// Recognizes [detail], which is a sentence in English without a code.
RefusalKind refusalOf(String channelId, String? detail) {
  final text = detail ?? '';
  return switch (channelId) {
    'telegram' when text.contains('rejected the bot token') =>
      RefusalKind.telegramToken,
    'telegram' when text.contains('webhook is set') =>
      RefusalKind.telegramWebhook,
    'telegram' when text.contains('Another program') =>
      RefusalKind.telegramElsewhere,
    'discord' when text.contains('Message Content Intent') =>
      RefusalKind.discordIntent,
    'discord' when text.contains('rejected the bot token') =>
      RefusalKind.discordToken,
    'slack' when text.contains('rejected a token') => RefusalKind.slackToken,
    'slack'
        when text.contains('lacks the scopes') ||
            text.contains('lacks a permission') =>
      RefusalKind.slackScopes,
    'slack' when text.contains('Socket Mode is off') => RefusalKind.slackSocket,
    'signal' when text.contains('has no account for this number') =>
      RefusalKind.signalNumber,
    'signal' when text.contains('Check the proxy sign-in') =>
      RefusalKind.signalSignIn,
    'signal' when text.contains('no signal-cli-rest-api at this address') =>
      RefusalKind.signalAddress,
    _ => RefusalKind.other,
  };
}

extension ChannelRefusals on Words {
  /// What is wrong and what helps. Null when only the details are known.
  String? channelRefusal(RefusalKind kind) => switch (kind) {
    RefusalKind.telegramToken => channelsRefusedTelegramToken,
    RefusalKind.telegramWebhook => channelsRefusedWebhook,
    RefusalKind.telegramElsewhere => channelsRefusedElsewhere,
    RefusalKind.discordToken => channelsRefusedDiscordToken,
    RefusalKind.discordIntent => channelsRefusedIntent,
    RefusalKind.slackToken => channelsRefusedSlackToken,
    RefusalKind.slackScopes => channelsRefusedScopes,
    RefusalKind.slackSocket => channelsRefusedSocket,
    RefusalKind.signalNumber => channelsRefusedNumber,
    RefusalKind.signalSignIn => channelsRefusedSignIn,
    RefusalKind.signalAddress => channelsRefusedAddress,
    RefusalKind.other => null,
  };

  /// What is wrong with a messenger, from [detail].
  String? channelDetail(
    String channelId,
    String? detail, {
    Iterable<String> secrets = const [],
  }) =>
      channelRefusal(refusalOf(channelId, detail)) ??
      switch (said(detail, secrets: secrets)) {
        final details? => channelsDetails(details),
        null => null,
      };

  /// Why connecting did not work. [secrets] are what was typed.
  String channelTrouble(
    Trouble trouble,
    ChannelView channel, {
    Iterable<String> secrets = const [],
  }) {
    final detail = channelDetail(channel.id, trouble.detail, secrets: secrets);
    final reason = switch (trouble.kind) {
      TroubleKind.rejected || TroubleKind.refusedByMachine => null,
      TroubleKind.notReady ||
      TroubleKind.unreachable ||
      TroubleKind.refused ||
      TroubleKind.unknownHost ||
      TroubleKind.timeout => channelsCantReach(channel.name),
      TroubleKind.busy => channelsBusy(channel.name),
      _ => this.trouble(trouble),
    };
    return switch ((reason, detail)) {
      (final reason?, _) => reason,
      (null, final detail?) => detail,
      (null, null) => channelsNotTaken(channel.name),
    };
  }
}
