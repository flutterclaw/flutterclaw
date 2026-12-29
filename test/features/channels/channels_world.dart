import 'package:fc_channels/fc_channels.dart';

import '../accounts/accounts_world.dart';

export '../accounts/accounts_world.dart';

/// The samples, with the fields the messengers really ask for.
TestApp channelsApp({bool isAndroid = false, bool isFromStore = false}) {
  final app = TestApp(isAndroid: isAndroid, isFromStore: isFromStore)
    ..fillWithSamples();
  app.thisPhone.channels.fields.addAll({
    'whatsapp': WhatsAppChannel().fields,
    'telegram': const TelegramChannel().fields,
    'discord': const DiscordChannel().fields,
    'slack': const SlackChannel().fields,
    'signal': const SignalChannel().fields,
  });
  return app;
}

const channelsList = Place(
  covers: [
    SettingsCover([ChannelsSpot()]),
  ],
);

Place channelPlace(String id) => Place(
  covers: [
    SettingsCover([const ChannelsSpot(), ChannelSpot(id)]),
  ],
);
