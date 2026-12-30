import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../auth/scopes.dart';
import '../wire/errors.dart';
import 'catalog_channels.dart';
import 'method_table.dart';

/// Adds `channels.pairing.*`: strangers who wrote to an agent in a chat app and
/// wait for the owner. Whoever may administer the phone can decide.
void registerSenders(MethodTable table) => table
  ..add('channels.pairing.list', _list, scope: Scope.pairing)
  ..add('channels.pairing.approve', _approve, scope: Scope.admin)
  ..add('channels.pairing.dismiss', _dismiss, scope: Scope.pairing);

const String _gone = 'pending DM access request no longer exists';

JsonMap _list(MethodCall call) {
  final hub = call.runtime.channels;
  final wanted = call.params.str('channel', min: 1);
  final accounts = [
    for (final channel in hub?.channels ?? const <ChannelView>[])
      if (channel.isConfigured && (wanted == null || channel.id == wanted))
        channel,
  ];
  if (wanted != null && accounts.isEmpty) {
    throw OpenClawError.invalid('unknown pairing channel: $wanted');
  }
  // What strangers call themselves is for those who decide.
  final requests = call.isByAdministrator
      ? _waitingIn(hub)
      : const <SenderRequest>[];
  return {
    'accounts': [for (final channel in accounts) _accountOf(channel)],
    'requests': [
      for (final channel in accounts)
        for (final request in requests)
          if (request.channel == channel.id) _row(channel, request),
    ],
    // Who may give commands in a chat app is chosen on the phone, so clients
    // do not offer it.
    'commandOwnerConfigured': true,
    'limits': {
      'pendingPerAccount': SenderRequest.maxWaiting,
      'ttlMs': SenderRequest.keptFor.inMilliseconds,
    },
  };
}

/// Those who get no answer yet. Whether somebody else is the owner is only for
/// the phone to ask, and no client can say it.
List<SenderRequest> _waitingIn(ChannelHub? hub) => [
  for (final request in hub?.requests ?? const <SenderRequest>[])
    if (!request.isAnswered) request,
];

JsonMap _accountOf(ChannelView channel) => {
  'channel': channel.id,
  'channelLabel': channel.name,
  'accountId': channelAccount,
  'accountLabel': ?channel.accountName,
  'notifySupported': true,
};

JsonMap _row(ChannelView channel, SenderRequest request) => {
  'requestId': request.id,
  ..._accountOf(channel),
  'senderId': request.senderId,
  'senderLabel': request.isGroup ? 'Group' : 'Sender',
  'metadata': {'name': ?request.senderName, 'code': request.code},
  'createdAt': _iso(request.createdAt),
  'lastSeenAt': _iso(request.createdAt),
  'expiresAt': _iso(request.createdAt.add(SenderRequest.keptFor)),
};

String _iso(DateTime time) => time.toUtc().toIso8601String();

Future<JsonMap> _approve(MethodCall call) async {
  final params = call.params;
  final request = await _decide(call, allow: true);
  return {
    'requestId': request.id,
    'senderId': request.senderId,
    // The phone always tells them.
    'notification': 'sent',
    'commandOwnerBootstrap': params.flag('bootstrapCommandOwner')
        ? 'unavailable'
        : 'not-requested',
    // A phone has no accounts for other people.
    'identityLink': params.has('linkProfileId')
        ? 'unavailable'
        : 'not-requested',
  };
}

Future<JsonMap> _dismiss(MethodCall call) async {
  final request = await _decide(call, allow: false);
  return {'requestId': request.id, 'senderId': request.senderId};
}

Future<SenderRequest> _decide(MethodCall call, {required bool allow}) async {
  if (!call.isByAdministrator) throw OpenClawError.missingScope(Scope.admin);
  final params = call.params
    ..require(const ['channel', 'accountId', 'requestId']);
  final id = params.requireStr('requestId');
  final channel = params.requireStr('channel');
  final hub = call.runtime.channels;
  final request = _waitingIn(hub)
      .where((request) => request.id == id && request.channel == channel)
      .firstOrNull;
  if (hub == null || request == null) throw const OpenClawError.invalid(_gone);
  try {
    await hub.decide(id, allow: allow);
  } on RuntimeRefusal catch (refusal) {
    // Somebody was faster on the phone.
    if (refusal.reason != RefusalReason.notFound) rethrow;
    throw const OpenClawError.invalid(_gone);
  }
  return request;
}
