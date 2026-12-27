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
    'connected' => channelsConnected,
    'connecting' => channelsConnecting,
    'reconnecting' => channelsReconnecting,
    'needs_attention' => channelsAttention,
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

  /// Who has the [id] that decides about their rights. Anybody can take any
  /// name, so the id stands next to it.
  String channelPerson(String? name, String id) {
    final called = revealed(name?.trim() ?? '');
    return called.isEmpty || called == revealed(id)
        ? revealed(id)
        : channelsNamed(called, revealed(id));
  }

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
  'connected' => FcTone.success,
  'needs_attention' => FcTone.danger,
  _ => FcTone.neutral,
};
