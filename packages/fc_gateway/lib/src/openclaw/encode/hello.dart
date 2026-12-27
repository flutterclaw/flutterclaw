import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';

import '../auth/admitted_client.dart';
import '../methods/catalog.dart';
import '../wire/connect_params.dart';
import '../wire/connection.dart';
import '../wire/hub.dart';
import '../wire/session_keys.dart';

/// Limits a client is told in its greeting.
abstract final class WireLimits {
  /// Of one message, in bytes.
  static const int message = 16 << 20;

  /// What a client may send before it has signed in.
  static const int beforeSignIn = 64 << 10;

  /// A client that lets this much pile up is disconnected.
  static const int buffered = 8 << 20;

  /// Of one attachment. Base64 adds a third, so it fits in a message.
  static const int attachment = 10 << 20;
  static const int image = 6 << 20;
}

const String _scopedDeltas = 'session-scoped-stream-deltas';

/// The answer to `connect`.
JsonMap helloOk(OpenClawConnection connection, AdmittedClient admission) {
  final hub = connection.hub;
  final runtime = hub.context.runtime;
  final isNode = connection.isNode;
  final agent = runtime.agents.defaultAgent;
  return {
    'type': 'hello-ok',
    'protocol': ProtocolVersion.current,
    'server': {
      'version': runtime.identity.version,
      'bootId': runtime.identity.instanceId,
      'connId': connection.id,
    },
    'features': {
      'methods': hub.table.advertised,
      'events': hub.table.events,
      'capabilities': [
        ...hub.table.capabilities,
        // Said back to those that can do without the text of other chats.
        if (connection.can(_scopedDeltas)) _scopedDeltas,
      ],
    },
    'snapshot': {
      'suspension': const {'phase': 'accepting'},
      'presence': isNode ? const <Object>[] : hub.presence(),
      'health': isNode ? const {'ok': true} : healthSnapshot(hub),
      'stateVersion': hub.stateVersion,
      'uptimeMs': hub.uptime.inMilliseconds,
      if (!isNode)
        'sessionDefaults': {
          'defaultAgentId': agent.id,
          'modelConfigured': runtime.models.defaultModel != null,
          'ownership': 'sole',
          'selectionRequired': false,
          'mainKey': SessionKeys.mainKey,
          'mainSessionKey': SessionKeys.mainOf(agent.id),
          'scope': 'per-sender',
        },
      if (connection.scopes.isAdmin) 'authMode': 'token',
    },
    'auth': withoutNulls({
      'method': admission.method.word,
      'role': connection.connect.role,
      'scopes': connection.scopes.names,
      if (!isNode) ...{
        'roleAllowsAdmin': connection.caller.principal.canAdminister,
        'recoveryScope': _recoveryScope(connection),
      },
      'deviceToken': admission.deviceToken,
      'issuedAtMs': admission.issuedAt?.millisecondsSinceEpoch,
      if (admission.operatorToken case final token?)
        'deviceTokens': [
          {
            'deviceToken': token,
            'role': 'operator',
            'scopes': admission.operatorScopes,
            'issuedAtMs': admission.issuedAt?.millisecondsSinceEpoch,
          },
        ],
    }),
    'policy': {
      'maxPayload': WireLimits.message,
      'maxBufferedBytes': WireLimits.buffered,
      'tickIntervalMs': OpenClawHub.tickInterval.inMilliseconds,
      'attachments': const {
        'maxBytes': WireLimits.attachment,
        'maxImageBytes': WireLimits.image,
      },
    },
  };
}

/// Clients keep unsent messages under this name, so that they are never sent to
/// another phone or on behalf of somebody else.
String _recoveryScope(OpenClawConnection connection) => base64UrlNoPad(
  sha256
      .convert(
        utf8.encode(
          jsonEncode([
            connection.hub.context.runtime.identity.installId,
            connection.caller.id,
          ]),
        ),
      )
      .bytes,
);
