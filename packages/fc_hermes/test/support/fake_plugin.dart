import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

/// The mobile connector plugin in memory.
final class FakePlugin implements HermesTransport {
  static const String root = '/api/plugins/hermes-mobile-app-connector';

  /// What was registered, by profile.
  final Map<String, JsonMap> registrations = {};
  final List<JsonMap> waiting = [];
  final Map<String, List<JsonMap>> results = {};
  int claims = 0;

  /// The clock of the server, which is years behind the one of the phone.
  static const double _now = 1700000000.5;

  /// What registering and claiming wait for, by profile.
  final Map<String, Future<void>> gates = {};

  /// Profiles whose requests cannot be claimed, and what the server says.
  final Map<String, HttpReply> claimFailures = {};

  HermesFailure? registrationFailure;

  /// Failures for the next deliveries.
  final List<Object> deliveryFailures = [];

  void request(
    String id,
    String operation, [
    JsonMap arguments = const {},
    Duration life = const Duration(seconds: 20),
  ]) => waiting.add({
    'id': id,
    'lease': 'lease-$id-$claims',
    'operation': operation,
    'arguments': arguments,
    'created_at': _now,
    'expires_at': _now + life.inSeconds,
  });

  @override
  Future<HttpReply> send(HttpCall call, {Duration? timeout}) async {
    final body = tryDecodeJsonObject(utf8.decode(call.body)) ?? const {};
    final profile = call.query['profile'] ?? 'default';
    final path = call.path.substring(root.length);
    await gates[profile];
    if (path == '/devices/phone' && call.method == 'PUT') {
      if (registrationFailure case final HermesFailure failure) throw failure;
      registrations[profile] = body;
      return HttpReply.json({'ok': true});
    }
    final token = call.headers['x-hermes-mobile-device-token'];
    if (registrations[profile]?['token'] != token) {
      return HttpReply.json({'detail': 'Device is not paired'}, status: 403);
    }
    if (path == '/devices/phone/pending') {
      claims++;
      if (claimFailures[profile] case final HttpReply failure) return failure;
      final batch = waiting.take(4).toList();
      waiting.removeRange(0, batch.length);
      return HttpReply.json({'requests': batch});
    }
    if (deliveryFailures.isNotEmpty) {
      switch (deliveryFailures.removeAt(0)) {
        case final int status:
          return HttpReply.json({'detail': 'busy'}, status: status);
        case final Object error:
          // ignore: only_throw_errors, the test decides what fails.
          throw error;
      }
    }
    results.putIfAbsent(path.split('/').last, () => []).add(body);
    return HttpReply.json({'ok': true});
  }

  @override
  Future<HttpReply> open(
    HttpCall call, {
    UploadBody? upload,
    CancelToken? cancel,
  }) => send(call);

  @override
  void close() {}
}
