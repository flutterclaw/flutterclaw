import 'package:fc_core/fc_core.dart';

import '../api/api_client.dart';
import '../unsupported.dart';
import '../wire/json_fields.dart';
import 'sharing.dart';

/// The REST endpoints of the mobile connector plugin.
final class DeviceRequestsApi {
  DeviceRequestsApi(
    this._client, {
    required this.deviceId,
    required this.deviceToken,
  });

  static const String _root = '/api/plugins/hermes-mobile-app-connector';

  final ApiClient _client;
  final String deviceId;
  final String deviceToken;

  /// Null if the server does not have the plugin, or has switched it off.
  static Future<DeviceAccessSetup?> setup(ApiClient client) async {
    try {
      final json = await client.object('GET', '$_root/setup');
      return DeviceAccessSetup(
        protocolVersion: json.integer('protocol_version') ?? 0,
        pluginVersion: json.str('plugin_version') ?? '',
        profiles: json.strings('profiles'),
      );
    } on HermesUnsupported {
      return null;
    } on HermesApiError catch (error) {
      if (error.isNotFound) return null;
      rethrow;
    }
  }

  Future<void> register(DeviceSharing sharing, {required String profile}) =>
      _client.json(
        'PUT',
        _device,
        query: {'profile': profile},
        body: sharing.toWire(deviceToken),
      );

  /// Takes up to four requests for 35 seconds.
  ///
  /// Throws [DeviceNotPaired] if the server does not know this phone.
  Future<List<ClaimedRequest>> claim({required String profile}) async {
    final json = await _paired(
      () => _client.object(
        'POST',
        '$_device/pending',
        query: {'profile': profile},
        headers: _token,
        timeout: const Duration(seconds: 15),
      ),
    );
    return [
      for (final item in json.objects('requests'))
        if (item.text('id') != null && item.text('lease') != null)
          ClaimedRequest(
            id: item.requireStr('id'),
            lease: item.requireStr('lease'),
            operation: item.str('operation') ?? '',
            arguments: item.object('arguments') ?? const {},
            expiresAt: item.epoch('expires_at'),
          ),
    ];
  }

  /// Repeating an answer that has arrived is harmless.
  Future<void> answer(
    ClaimedRequest request,
    JsonMap result, {
    required String profile,
  }) => _paired(
    () => _client.json(
      'POST',
      '$_device/results/${Uri.encodeComponent(request.id)}',
      query: {'profile': profile},
      headers: _token,
      body: {'lease': request.lease, 'result': result},
      timeout: const Duration(seconds: 15),
    ),
  );

  String get _device => '$_root/devices/${Uri.encodeComponent(deviceId)}';

  Map<String, String> get _token => {
    'x-hermes-mobile-device-token': deviceToken,
  };

  /// The sign-in was accepted, so a 403 is about the device.
  Future<T> _paired<T>(Future<T> Function() send) async {
    try {
      return await send();
    } on HermesApiError catch (error) {
      if (error.status == 403) throw const DeviceNotPaired();
      rethrow;
    }
  }
}

/// The plugin on a server.
final class DeviceAccessSetup {
  const DeviceAccessSetup({
    required this.protocolVersion,
    required this.pluginVersion,
    required this.profiles,
  });

  static const int knownProtocol = 2;

  final int protocolVersion;
  final String pluginVersion;

  /// The agents a phone can be shared with, one by one.
  final List<String> profiles;

  bool get isSupported => protocolVersion == knownProtocol;
}

/// A request this phone has taken.
final class ClaimedRequest {
  const ClaimedRequest({
    required this.id,
    required this.lease,
    required this.operation,
    required this.arguments,
    this.expiresAt,
  });

  final String id;

  /// Proves that the answer belongs to the latest claim.
  final String lease;
  final String operation;
  final JsonMap arguments;
  final DateTime? expiresAt;
}

/// The server does not know this phone, or knows it with another token.
/// Registering again helps. The sign-in is still good.
final class DeviceNotPaired implements Exception {
  const DeviceNotPaired();

  @override
  String toString() => 'The server does not know this device';
}
