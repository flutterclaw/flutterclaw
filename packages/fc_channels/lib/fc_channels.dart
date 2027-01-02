/// Messaging channels: what they share, and the services behind them.
///
/// `LocalChannelHub` puts them together. An adapter implements `ChannelKind` and
/// `ChannelAdapter` and only translates between its service and the core.
library;

export 'src/adapter/channel_adapter.dart';
export 'src/adapter/channel_event.dart';
export 'src/adapter/channel_linking.dart';
export 'src/adapter/service_client.dart';
export 'src/adapter/thread_history.dart';
export 'src/core/local_channel_hub.dart';
export 'src/core/owner_link.dart' show OwnerLink;
export 'src/core/stranger_brake.dart' show StrangerBrake;
export 'src/discord/discord_channel.dart' show DiscordChannel;
export 'src/signal/signal_channel.dart' show SignalChannel;
export 'src/slack/slack_channel.dart' show SlackChannel;
export 'src/slack/slack_manifest.dart';
export 'src/telegram/telegram_channel.dart' show TelegramChannel;
export 'src/whatsapp/whatsapp_channel.dart'
    show WhatsAppChannel, WhatsAppOpener;
