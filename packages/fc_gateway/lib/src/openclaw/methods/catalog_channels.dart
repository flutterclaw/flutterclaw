import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../auth/scopes.dart';
import '../wire/errors.dart';
import 'channel_senders.dart';
import 'method_table.dart';

/// Each messenger has one account on a phone.
const String channelAccount = 'default';

/// The answer of `channels.status`: the chat apps the phone is set up for.
JsonMap channelStatus(List<ChannelView> channels, {required DateTime now}) => {
  'ts': now.millisecondsSinceEpoch,
  'channelOrder': [for (final channel in channels) channel.id],
  'channelLabels': {for (final channel in channels) channel.id: channel.name},
  'channelDetailLabels': {
    for (final channel in channels) channel.id: channel.name,
  },
  'channelMeta': [
    for (final channel in channels)
      {'id': channel.id, 'label': channel.name, 'detailLabel': channel.name},
  ],
  'channels': {
    for (final channel in channels)
      channel.id: {
        'configured': channel.isConfigured,
        'running': channel.isEnabled && channel.isConfigured,
      },
  },
  'channelAccounts': {
    for (final channel in channels)
      channel.id: [
        withoutNulls({
          'accountId': channelAccount,
          'name': channel.accountName,
          'enabled': channel.isEnabled,
          'configured': channel.isConfigured,
          'running': channel.isEnabled && channel.isConfigured,
          'connected': channel.state == 'connected',
          'lastError': channel.state == 'needs_attention'
              ? channel.detail
              : null,
        }),
      ],
  },
  'channelDefaultAccountId': {
    for (final channel in channels) channel.id: channelAccount,
  },
};

/// Adds `channels.*`. Accounts are set up on the phone only.
void registerChannels(MethodTable table) {
  table.add(
    'channels.status',
    (call) => channelStatus(
      call.runtime.channels?.channels ?? const [],
      now: call.context.clock.now(),
    ),
    scope: Scope.read,
  );
  registerSenders(table);
  for (final name in const [
    'channels.start',
    'channels.stop',
    'channels.logout',
    'web.login.start',
    'web.login.wait',
  ]) {
    table.add(
      name,
      (call) => throw const OpenClawError.unavailable(
        'channels are set up in the app on the phone',
      ),
      scope: Scope.admin,
      isAdvertised: false,
    );
  }
}
