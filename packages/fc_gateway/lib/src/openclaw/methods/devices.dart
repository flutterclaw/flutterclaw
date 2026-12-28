import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart' show RuntimeWords;

import '../../auth/client_record.dart';
import '../../server/network.dart';
import '../../settings.dart';
import '../auth/scopes.dart';
import '../encode/devices.dart';
import '../encode/presence.dart';
import '../wire/errors.dart';
import '../wire/hub.dart';
import 'method_table.dart';

/// Adds the methods to pair devices and to manage those that are paired.
void registerDevices(MethodTable table, OpenClawHub hub) {
  final devices = _DeviceMethods(hub);
  table
    ..add('device.pair.list', devices.list, scope: Scope.pairing)
    ..add('device.pair.approve', devices.approve, scope: Scope.pairing)
    ..add('device.pair.reject', devices.reject, scope: Scope.pairing)
    ..add('device.pair.remove', devices.remove, scope: Scope.pairing)
    ..add('device.pair.rename', devices.rename, scope: Scope.pairing)
    ..add('device.pair.setupCode', devices.setupCode, scope: Scope.admin)
    ..add('device.token.rotate', devices.rotate, scope: Scope.pairing)
    ..add('device.token.revoke', devices.revoke, scope: Scope.pairing)
    ..announceEvents(const [
      'device.pair.requested',
      'device.pair.resolved',
      'device.pair.changed',
      'device.pair.setup.completed',
    ]);
}

final class _DeviceMethods {
  _DeviceMethods(this._hub);

  final OpenClawHub _hub;

  /// Somebody who may not administer the phone sees and manages only his own
  /// device.
  static bool _mayManage(MethodCall call, String deviceId) =>
      call.isByAdministrator || call.from.deviceId == deviceId;

  Iterable<ClientRecord> get _paired =>
      _hub.context.clients.clients.where((client) => client.device != null);

  bool _isConnected(String deviceId) =>
      _hub.connections.any((c) => c.deviceId == deviceId);

  JsonMap list(MethodCall call) => {
    'pending': [
      for (final request in _hub.pairing.waiting)
        if (_mayManage(call, request.device.deviceId)) pairingRow(request),
    ],
    'paired': [
      for (final client in _paired)
        if (_mayManage(call, client.device!.deviceId))
          deviceRow(client, isConnected: _isConnected(client.device!.deviceId)),
    ],
  };

  JsonMap approve(MethodCall call) {
    final id = call.params.requireStr('requestId').trim();
    final request = _hub.pairing.find(id);
    if (request == null) throw const OpenClawError.invalid('unknown requestId');
    // Letting somebody in, or giving a device more, is up to administrators.
    if (!call.scopes.isAdmin || !call.principal.canAdminister) {
      throw const OpenClawError.invalid('device pairing approval denied');
    }
    final device = _hub.pairing.approve(id);
    if (device == null) throw const OpenClawError.invalid('unknown requestId');
    return {'requestId': id, 'device': deviceRow(device)};
  }

  JsonMap reject(MethodCall call) {
    final id = call.params.requireStr('requestId').trim();
    final request = _hub.pairing.find(id);
    if (request == null) throw const OpenClawError.invalid('unknown requestId');
    if (!_mayManage(call, request.device.deviceId)) {
      throw const OpenClawError.invalid('device pairing rejection denied');
    }
    _hub.pairing.deny(id);
    return {'requestId': id, 'deviceId': request.device.deviceId};
  }

  JsonMap remove(MethodCall call) {
    final client = _managed(call, 'device pairing removal denied');
    final deviceId = client.device!.deviceId;
    // It may be the device of the caller, who has to hear that it worked.
    call.afterwards(() => _hub.context.clients.revoke(client.id));
    return {'deviceId': deviceId};
  }

  JsonMap rename(MethodCall call) {
    final label = call.params.requireStr('label', max: 64).trim();
    if (label.isEmpty) throw const OpenClawError.invalid('label required');
    final client = _managed(call, 'device pairing rename denied');
    _hub.context.clients.update(client.id, label: label);
    _hub.broadcast('device.pair.changed', const <String, Object?>{});
    return {'deviceId': client.device!.deviceId, 'label': label};
  }

  JsonMap rotate(MethodCall call) {
    const denied = 'device token rotation denied';
    final (client, role) = _token(call, denied);
    final deviceId = client.device!.deviceId;
    final scopes = client.device!.roles[role]!;
    final wanted = call.params.strings('scopes');
    if (wanted != null && ScopeSet(scopes).missing(wanted) != null) {
      throw const OpenClawError.invalid(denied);
    }
    final token = _hub.context.clients.issueDeviceToken(
      client.id,
      asNode: role == 'node',
    );
    _disconnect(call, deviceId, role);
    final isOwn = call.from.deviceId == deviceId;
    return {
      'deviceId': deviceId,
      'role': role,
      if (isOwn) 'token': token,
      'scopes': wanted ?? scopes,
      'rotatedAtMs': _hub.nowMs,
      'tokenDelivery': isOwn ? 'in-band' : 'withheld-cross-device',
    };
  }

  JsonMap revoke(MethodCall call) {
    final (client, role) = _token(call, 'device token revocation denied');
    final deviceId = client.device!.deviceId;
    _hub.context.clients.revokeDeviceToken(client.id, asNode: role == 'node');
    _disconnect(call, deviceId, role);
    return {'deviceId': deviceId, 'role': role, 'revokedAtMs': _hub.nowMs};
  }

  Future<JsonMap> setupCode(MethodCall call) async {
    final params = call.params;
    final given = params.str('publicUrl', min: 1);
    final profile = params.oneOf('bootstrapProfile', const [
      'limited',
      'node',
      'voice-node',
    ]);
    if (profile != null && profile != 'limited') {
      throw OpenClawError.unavailable(
        'setup codes for $profile are not available on this phone',
      );
    }
    final urls = given == null ? await _ownAddresses() : [_webSocketUrl(given)];
    if (urls.isEmpty) {
      throw OpenClawError.invalid(
        call.runtime.say(
          'Only this phone itself can reach its gateway. Allow access from the network in '
          'the settings of FlutterClaw, or pass publicUrl.',
        ),
        details: const {'code': 'DEVICE_PAIR_GATEWAY_LOOPBACK_ONLY'},
      );
    }
    final code = _hub.context.setupCodes.create(
      canApprove: call.principal.canApprove,
      canAdminister: profile == null && call.principal.canAdminister,
    );
    return {
      'setupId': code.id,
      'expiresAtMs': code.expiresAt.millisecondsSinceEpoch,
      'setupCode': code.encode(urls),
      'gatewayUrl': '${urls.first}',
      if (urls.length > 1)
        'gatewayUrls': [
          '${urls.first}',
          ...urls.skip(1).take(7).map((u) => '$u'),
        ],
      'auth': 'token',
      'urlSource': given == null ? 'gateway.bind=lan' : 'request.publicUrl',
      'access': code.canAdminister ? 'full' : 'limited',
    };
  }

  Future<List<Uri>> _ownAddresses() async {
    final settings = _hub.context.settings;
    if (settings.reach != GatewayReach.network) return const [];
    return [
      for (final local in await const SystemNetworks().addresses())
        Uri(
          scheme: 'ws',
          host: local.address.address,
          port: settings.openClawPort,
        ),
    ];
  }

  static Uri _webSocketUrl(String text) {
    final uri = Uri.tryParse(text.trim());
    final scheme = switch (uri?.scheme) {
      'ws' || 'http' => 'ws',
      'wss' || 'https' => 'wss',
      _ => null,
    };
    if (uri == null || scheme == null || uri.host.isEmpty) {
      throw const OpenClawError.invalid(
        'publicUrl must be a ws, wss, http or https URL',
      );
    }
    return uri.replace(scheme: scheme);
  }

  ClientRecord _managed(MethodCall call, String denied) {
    final deviceId = call.params.requireStr('deviceId').trim();
    if (!_mayManage(call, deviceId)) throw OpenClawError.invalid(denied);
    return _hub.context.clients.findDevice(deviceId) ??
        (throw const OpenClawError.invalid('unknown deviceId'));
  }

  /// The device and the role whose token is to be changed.
  (ClientRecord, String) _token(MethodCall call, String denied) {
    final deviceId = call.params.requireStr('deviceId').trim();
    final role = call.params.requireStr('role').trim();
    final client = _hub.context.clients.findDevice(deviceId);
    if (client == null ||
        !_mayManage(call, deviceId) ||
        !client.device!.roles.containsKey(role) ||
        (role != 'operator' && !call.scopes.isAdmin)) {
      throw OpenClawError.invalid(denied);
    }
    return (client, role);
  }

  /// Ends the connections that use a token that no longer works.
  void _disconnect(MethodCall call, String deviceId, String role) =>
      call.afterwards(() {
        for (final connection in [..._hub.connections]) {
          if (connection.deviceId == deviceId &&
              connection.connect.role == role) {
            connection.signOut();
          }
        }
      });
}
