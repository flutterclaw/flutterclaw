import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'rest_context.dart';
import 'rest_error.dart';
import 'rest_input.dart';
import 'views/wire_time.dart';

/// `/api/messaging/platforms`: the messengers of the phone and how they are.
///
/// A client can turn one off and on. Setting it up needs its secret, which is
/// only entered on the phone, so no field for that is offered.
void addMessagingRoutes(RestContext rest) {
  rest
    ..on('GET', '/api/messaging/platforms', (request, _) {
      rest.agentOfRequest(request);
      final rows = _rows(rest.runtime);
      return HttpReply.json({
        'signature': _signature(rows),
        'env_path': '',
        'gateway_start_command': '',
        'platforms': rows,
        'available': <Object?>[],
      });
    })
    ..on('GET', '/api/messaging/platforms/signature', (_, _) {
      return HttpReply.json({'signature': _signature(_rows(rest.runtime))});
    })
    ..admin('PUT', '/api/messaging/platforms/{id}', (request, args) async {
      final body = await RestBody.read(request);
      return HttpReply.json(await _update(rest.runtime, args['id']!, body));
    });
}

List<JsonMap> _rows(ClawRuntime runtime) => [
  for (final channel in runtime.channels?.channels ?? const <ChannelView>[])
    _row(channel),
];

/// Changes whenever something in [rows] does. Clients ask for it often and load
/// the list only then.
String _signature(List<JsonMap> rows) =>
    sha256.convert(utf8.encode(jsonEncode(rows))).toString().substring(0, 16);

JsonMap _row(ChannelView channel) {
  final isBroken = channel.state == 'needs_attention';
  return {
    'id': channel.id,
    'name': channel.name,
    'description': '',
    'docs_url': '',
    'enabled': channel.isEnabled,
    'configured': channel.isConfigured,
    'gateway_running': true,
    'state': _state(channel),
    'error_code': isBroken ? channel.fault?.name : null,
    'error_message': isBroken ? channel.detail : null,
    'updated_at': switch (channel.lastActivityAt) {
      final at? => isoTime(at),
      null => null,
    },
    'home_channel': null,
    'env_vars': <Object?>[],
  };
}

String _state(ChannelView channel) {
  if (!channel.isConfigured) {
    return channel.isEnabled ? 'not_configured' : 'disabled';
  }
  return !channel.isEnabled
      ? 'disabled'
      : switch (channel.state) {
          'connected' || 'connecting' => channel.state,
          'needs_attention' => 'fatal',
          _ => 'retrying',
        };
}

Future<JsonMap> _update(ClawRuntime runtime, String id, RestBody body) async {
  ChannelView? find() => runtime.channels?.channels
      .where((channel) => channel.id == id)
      .firstOrNull;
  final channel = find();
  if (channel == null) throw RestError.notFound('Unknown platform: $id');
  final hasSecrets =
      (body.json.object('env')?.isNotEmpty ?? false) ||
      body.json.strings('clear_env').isNotEmpty;
  if (hasSecrets || !channel.isConfigured) {
    throw RestError.badRequest(
      runtime.say('Messengers are set up in the app on the phone.'),
    );
  }
  await runtime.channels!.setEnabled(
    id,
    enabled: body.requireBoolean('enabled'),
  );
  return {
    'ok': true,
    'platform': id,
    'hot_served': true,
    'live': {'applied': true, 'state': _state(find() ?? channel)},
  };
}
