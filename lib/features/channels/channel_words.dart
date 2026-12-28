import 'package:fc_design/fc_design.dart';

import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'channel_logic.dart';

extension ChannelTexts on Words {
  /// What a messenger is good for, for somebody who chooses.
  String channelAbout(String id) => switch (id) {
    'telegram' => channelsAboutTelegram,
    'discord' => channelsAboutDiscord,
    'slack' => channelsAboutSlack,
    'signal' => channelsAboutSignal,
    'whatsapp' => channelsAboutWhatsapp,
    _ => channelsAboutOther,
  };

  /// One or two words about how a connected messenger is doing.
  String channelState(ChannelView channel) => switch (channel.state) {
    _ when !channel.isEnabled => channelsPaused,
    _ when channel.fault == ChannelFault.agentMissing => channelsNoAgent,
    _ when channel.needsOwner => channelsAttention,
    'connected' => channelsConnected,
    'connecting' => channelsConnecting,
    'reconnecting' => channelsReconnecting,
    _ => channelsOff,
  };

  /// The name of a field in its form. Null for one nobody wrote help for.
  String? channelField(String channel, String key) => switch ((channel, key)) {
    ('telegram' || 'discord', 'token') => channelsToken,
    ('slack', 'bot_token') => channelsBotToken,
    ('slack', 'app_token') => channelsAppToken,
    ('signal', 'url') => channelsServer,
    ('signal', 'number') => channelsNumber,
    ('signal', 'login') => channelsProxy,
    _ => null,
  };

  String? channelProblem(FieldProblem? problem) => switch (problem) {
    null => null,
    FieldProblem.telegramToken => channelsNotTelegramToken,
    FieldProblem.slackBotToken => channelsNotBotToken,
    FieldProblem.slackAppToken => channelsNotAppToken,
    FieldProblem.address => channelsNotAddress,
    FieldProblem.addressNotPrivate => channelsNotPrivate,
    FieldProblem.phoneNumber => channelsNotNumber,
  };
}

FcTone channelTone(ChannelView channel) => switch (channel.state) {
  _ when !channel.isEnabled => FcTone.neutral,
  _ when channel.needsOwner => FcTone.danger,
  'connected' => FcTone.success,
  _ => FcTone.neutral,
};
