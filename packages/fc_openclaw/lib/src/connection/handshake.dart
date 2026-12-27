import 'dart:async';

import 'package:fc_core/fc_core.dart';

import '../identity/client_identity.dart';
import '../identity/device_identity.dart';
import '../identity/device_signature.dart';
import '../models/hello.dart';
import '../wire/errors.dart';
import '../wire/timers.dart';
import 'credentials.dart';
import 'gateway_link.dart';
import 'profile.dart';

/// Answers the gateway's challenge with a signed `connect` request.
final class Handshake {
  const Handshake({
    required this.identity,
    required this.client,
    required this.profile,
    required this.auth,
  });

  final DeviceIdentity identity;
  final ClientIdentity client;
  final ConnectProfile profile;
  final ConnectAuth auth;

  /// Returns the gateway's welcome.
  ///
  /// Throws [GatewayTimeout] if no challenge arrives within
  /// [challengeTimeout] or no answer within [answerTimeout],
  /// [GatewayRejected] if the gateway refuses, and [NotConnected] if the link
  /// ends.
  Future<GatewayHello> perform(
    GatewayLink link, {
    required Duration challengeTimeout,
    required Duration answerTimeout,
    TimerFactory timers = systemTimer,
  }) async {
    final challenge = await _challenge(link, challengeTimeout, timers);
    final payload = await link.request(
      'connect',
      params: await buildParams(challenge),
      timeout: answerTimeout,
    );
    try {
      return GatewayHello.fromJson(asJsonMap(payload) ?? const {});
    } on FormatException catch (error) {
      throw UnexpectedAnswer('connect', error.message);
    }
  }

  static Future<ConnectChallenge> _challenge(
    GatewayLink link,
    Duration timeout,
    TimerFactory timers,
  ) {
    final result = Completer<ConnectChallenge>();
    final timer = timers(timeout, () {
      if (!result.isCompleted) {
        result.completeError(GatewayTimeout('connect.challenge', timeout));
      }
    });
    link.challenge.then((challenge) {
      if (!result.isCompleted) result.complete(challenge);
    }).ignore();
    link.closed.then((_) {
      if (!result.isCompleted) {
        result.completeError(const NotConnected(wasSent: false));
      }
    }).ignore();
    return result.future.whenComplete(timer.cancel);
  }

  /// The `connect` parameters. Absent values are left out: the gateway refuses
  /// null members and unknown ones.
  Future<JsonMap> buildParams(ConnectChallenge challenge) async => {
    'minProtocol': profile.minProtocol,
    'maxProtocol': ConnectProfile.maxProtocol,
    'client': client.toJson(mode: profile.mode),
    'role': profile.role,
    'scopes': auth.scopes,
    ...profile.declaration(),
    'auth': ?auth.toJson(),
    'device': await identity.prove(
      SignedConnect(
        deviceId: identity.deviceId,
        clientId: client.id,
        clientMode: profile.mode,
        role: profile.role,
        scopes: auth.scopes,
        signedAtMs: challenge.ts,
        token: auth.signedToken,
        nonce: challenge.nonce,
        platform: client.platform,
        deviceFamily: client.deviceFamily,
      ),
    ),
    'locale': ?client.locale,
    'userAgent': client.userAgent,
  };
}
