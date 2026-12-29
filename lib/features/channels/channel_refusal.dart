import '../../app/parts/said.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'channel_words.dart';

/// The one thing that helps against what is wrong with a messenger.
enum ChannelRemedy {
  /// It may work the next time.
  retry,

  /// Something in its form here has to be another.
  change,

  /// This phone has to be linked once more.
  link,

  /// Somebody else has to answer.
  chooseAgent,

  /// Something has to be done on a page of the messenger, see [faultPage].
  openPage,
}

ChannelRemedy remedyFor(ChannelFault fault, {bool isLinked = false}) =>
    switch (fault) {
      // Another device took the link of this one, and does so again.
      ChannelFault.usedElsewhere when isLinked => ChannelRemedy.link,
      ChannelFault.incomplete ||
      ChannelFault.malformed ||
      ChannelFault.tokenRejected ||
      ChannelFault.webhookSet ||
      ChannelFault.accountMissing ||
      ChannelFault.addressWrong ||
      ChannelFault.signInRefused => ChannelRemedy.change,
      ChannelFault.messageContentIntent ||
      ChannelFault.scopesMissing ||
      ChannelFault.socketModeOff => ChannelRemedy.openPage,
      ChannelFault.linkEnded ||
      ChannelFault.linkExpired ||
      ChannelFault.accountBlocked => ChannelRemedy.link,
      ChannelFault.agentMissing => ChannelRemedy.chooseAgent,
      ChannelFault.usedElsewhere ||
      ChannelFault.tooManyServers ||
      ChannelFault.appOutdated ||
      ChannelFault.refused ||
      ChannelFault.phoneLocked ||
      ChannelFault.notSaved ||
      ChannelFault.unreachable ||
      ChannelFault.noAnswer ||
      ChannelFault.rateLimited ||
      ChannelFault.other => ChannelRemedy.retry,
    };

extension WorthWaiting on Trouble {
  /// Nothing says that what was typed is wrong: the messenger could not be asked.
  /// See [Channels.save].
  bool get isAboutReaching => switch (channelFault) {
    ChannelFault.unreachable ||
    ChannelFault.noAnswer ||
    ChannelFault.rateLimited => true,
    _ => false,
  };
}

/// Where the messenger [channelId] has the setting that [fault] is about.
Uri? faultPage(String channelId, ChannelFault fault, List<String> details) =>
    remedyFor(fault) != ChannelRemedy.openPage
    ? null
    : switch (channelId) {
        // Of this very bot, when it is known.
        'discord' => switch (Uri.tryParse(details.firstOrNull ?? '')) {
          final page? when page.scheme == 'https' => page,
          _ => Uri.https('discord.com', '/developers/applications'),
        },
        'slack' => Uri.https('api.slack.com', '/apps'),
        _ => null,
      };

extension ChannelRefusals on Words {
  /// What is wrong and what helps. Null for [ChannelFault.other], of which only
  /// a technical sentence is known.
  String? channelFault(
    ChannelView channel,
    ChannelFault fault,
    List<String> details,
  ) {
    final name = channel.name;
    final id = channel.id;
    final about = details.firstOrNull;
    return switch (fault) {
      ChannelFault.incomplete =>
        about == null
            ? channelsFaultEmpty(name)
            : channelsFaultIncomplete(channelField(id, about) ?? about),
      ChannelFault.malformed => switch ((id, about)) {
        ('telegram', 'token') => channelsNotTelegramToken,
        ('slack', 'bot_token') => channelsNotBotToken,
        ('slack', 'app_token') => channelsNotAppToken,
        ('signal', 'url') => channelsNotAddress,
        ('signal' || 'whatsapp', 'number') => channelsNotNumber,
        (_, final key?) => channelsFaultMalformed(channelField(id, key) ?? key),
        (_, null) => channelsNotTaken(name),
      },
      ChannelFault.tokenRejected => switch (id) {
        'telegram' => channelsRefusedTelegramToken,
        'discord' => channelsRefusedDiscordToken,
        'slack' => channelsRefusedSlackToken,
        _ => channelsFaultToken(name),
      },
      ChannelFault.webhookSet => channelsRefusedWebhook,
      ChannelFault.usedElsewhere when id == 'whatsapp' => channelsFaultLinkUsed,
      ChannelFault.usedElsewhere => channelsRefusedElsewhere,
      ChannelFault.messageContentIntent => channelsRefusedIntent,
      ChannelFault.scopesMissing =>
        details.isEmpty
            ? channelsRefusedScopes
            : channelsFaultScopes(row(details)),
      ChannelFault.socketModeOff => channelsRefusedSocket,
      ChannelFault.accountMissing => channelsRefusedNumber,
      ChannelFault.addressWrong when id == 'whatsapp' => channelsFaultNetwork(
        name,
      ),
      ChannelFault.addressWrong => channelsRefusedAddress,
      ChannelFault.linkEnded => channelsFaultLinkEnded(name),
      ChannelFault.linkExpired => channelsFaultLinkExpired(name),
      ChannelFault.accountBlocked => channelsFaultBlocked(name),
      ChannelFault.signInRefused => channelsRefusedSignIn,
      ChannelFault.tooManyServers => channelsFaultServers,
      ChannelFault.appOutdated => channelsFaultOutdated(name),
      ChannelFault.refused => channelsFaultRefused(name),
      ChannelFault.phoneLocked => channelsFaultLocked(name),
      ChannelFault.notSaved => channelsFaultNotSaved,
      ChannelFault.agentMissing => channelsFaultAgent(name),
      ChannelFault.unreachable when id == 'signal' => channelsFaultServerOff,
      ChannelFault.unreachable => channelsCantReach(name),
      ChannelFault.noAnswer => channelsFaultNoAnswer(name),
      ChannelFault.rateLimited => channelsBusy(name),
      ChannelFault.other => null,
    };
  }

  /// What is wrong with [channel], which needs attention.
  String channelAttention(ChannelView channel) {
    final fault = channel.fault ?? ChannelFault.other;
    final text = channelFault(channel, fault, channel.faultDetails);
    return _withQuote(text, fault, channel.detail) ??
        channelsFaultOther(channel.name);
  }

  /// Why connecting did not work. [secrets] are what was typed.
  String channelTrouble(
    Trouble trouble,
    ChannelView channel, {
    Iterable<String> secrets = const [],
  }) {
    final fault = trouble.channelFault ?? ChannelFault.other;
    final reason =
        channelFault(channel, fault, trouble.reasonDetails) ??
        switch (trouble.kind) {
          TroubleKind.rejected || TroubleKind.refusedByMachine => null,
          TroubleKind.notReady ||
          TroubleKind.unreachable ||
          TroubleKind.refused ||
          TroubleKind.unknownHost ||
          TroubleKind.timeout => channelsCantReach(channel.name),
          TroubleKind.busy => channelsBusy(channel.name),
          _ => this.trouble(trouble),
        };
    return _withQuote(reason, fault, trouble.detail, secrets: secrets) ??
        channelsNotTaken(channel.name);
  }

  /// Adds what the messenger said where [text] alone does not say what is wrong.
  String? _withQuote(
    String? text,
    ChannelFault fault,
    String? detail, {
    Iterable<String> secrets = const [],
  }) {
    if (text != null && fault != ChannelFault.refused) return text;
    final quote = said(detail, secrets: secrets);
    if (quote == null) return text;
    return [?text, channelsDetails(quote)].join('\n');
  }
}
