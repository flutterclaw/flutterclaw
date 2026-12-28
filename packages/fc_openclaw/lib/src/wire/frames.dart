import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'errors.dart';

/// Encodes a request. A request without parameters carries no `params` key.
String encodeRequest({
  required String id,
  required String method,
  JsonMap? params,
}) =>
    jsonEncode({'type': 'req', 'id': id, 'method': method, 'params': ?params});

/// A frame sent by the gateway.
@immutable
sealed class GatewayFrame {
  const GatewayFrame();

  /// Reads a decoded frame, or returns null for anything that is not a response
  /// or an event. Newer gateways may add frame types, so unknown ones are
  /// skipped.
  static GatewayFrame? tryParse(Object? decoded) {
    final json = asJsonMap(decoded);
    if (json == null) return null;
    switch (json['type']) {
      case 'res':
        final id = json.str('id');
        if (id == null) return null;
        final ok = json.flag('ok');
        return GatewayResponse(
          id: id,
          payload: ok ? json['payload'] : null,
          error: ok ? null : GatewayError.fromJson(json.object('error') ?? {}),
        );
      case 'event':
        final name = json.text('event');
        if (name == null) return null;
        return GatewayEvent(
          name,
          payload: json['payload'],
          seq: json.integer('seq'),
        );
      default:
        return null;
    }
  }
}

/// The answer to one request. Some methods send two: an acknowledgement and,
/// much later, the result.
final class GatewayResponse extends GatewayFrame {
  const GatewayResponse({required this.id, this.payload, this.error});

  final String id;
  final Object? payload;

  /// Set exactly when the request failed.
  final GatewayError? error;
}

/// Something the gateway announced.
final class GatewayEvent extends GatewayFrame {
  const GatewayEvent(this.name, {this.payload, this.seq});

  final String name;
  final Object? payload;

  /// Position in this connection's broadcast order, counted from 1. Events
  /// meant for this connection only, such as `node.invoke.request`, have none.
  final int? seq;

  /// The payload as an object; empty when it is absent or something else.
  JsonMap get data => asJsonMap(payload) ?? const {};
}
