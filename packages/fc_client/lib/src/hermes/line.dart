import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../api/trouble.dart';
import 'session_leases.dart';
import 'troubles.dart';

/// Larger answers are decoded away from the isolate that draws the screen.
const int _decodeElsewhereBytes = 32 * 1024;

/// What a machine talks through: the connection with its typed methods, and
/// the REST calls.
final class HermesLine {
  HermesLine({
    required this.connection,
    required this.api,
    this.address,
    this.hadSignedIn = _never,
  }) : gateway = HermesGateway(connection),
       leases = SessionLeases(connection);

  static bool _never() => false;

  final HermesConnection connection;
  final HermesGateway gateway;
  final HermesApi api;
  final SessionLeases leases;

  /// Null for the server on this phone.
  final GatewayAddress? address;

  /// Whether somebody was signed in before, which tells an ended sign-in from
  /// none.
  final bool Function() hadSignedIn;

  Trouble troubleOf(Object error) =>
      hermesTrouble(error, address: address, hadSignedIn: hadSignedIn());

  /// Runs [work] and throws what goes wrong as a [Trouble].
  Future<T> attempt<T>(Future<T> Function() work) async {
    try {
      return await work();
    } on CancelledException {
      rethrow;
    } on Object catch (error, stack) {
      Error.throwWithStackTrace(troubleOf(error), stack);
    }
  }

  /// Fails at once while there is no connection, for what must not happen
  /// later, such as allowing something.
  void requireConnected() {
    switch (connection.state) {
      case HermesConnected():
        return;
      case HermesWaitingForNetwork():
        throw const Trouble(TroubleKind.offline, detail: 'not connected');
      case HermesBlocked(:final failure) || HermesRetrying(:final failure):
        throw troubleOf(failure);
      case HermesDisconnected() || HermesConnecting() || HermesClosed():
        throw const Trouble(TroubleKind.unreachable, detail: 'not connected');
    }
  }

  /// A REST read whose answer can be large, as a JSON object.
  ///
  /// Refusals are thrown as `ApiClient` throws them.
  Future<JsonMap> read(
    String path, {
    Map<String, Object?> query = const {},
  }) async {
    final reply = await api.client.transport.send(
      HttpCall('GET', path, query: ApiClient.queryOf(query)),
    );
    ApiClient.check(reply, path);
    final body = reply.body;
    final decoded = body.length > _decodeElsewhereBytes
        ? await _decodeElsewhere(body)
        : reply.json;
    return asJsonMap(decoded) ??
        (throw const HermesFailure(
          HermesFailureKind.protocolError,
          detail: 'The answer has an unexpected form',
        ));
  }

  /// In a function of its own, so that the closure that goes to the other
  /// isolate captures the bytes and nothing else.
  static Future<Object?> _decodeElsewhere(Uint8List body) => Isolate.run(() {
    try {
      return jsonDecode(utf8.decode(body, allowMalformed: true));
    } on FormatException {
      return null;
    }
  });
}
