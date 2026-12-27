import 'package:fc_core/fc_core.dart';

import '../connection/openclaw_connection.dart';
import '../models/device.dart';
import '../wire/errors.dart';

/// Devices paired with the gateway and the nodes among them. Most calls need
/// the scope `operator.pairing` or `operator.admin`.
final class DeviceApi {
  const DeviceApi(this._connection);

  final OpenClawConnection _connection;

  /// Fires when a device or node asks to be paired, or was answered.
  Stream<void> get changes => _connection.events
      .where(
        (e) => const {
          'device.pair.requested',
          'device.pair.changed',
          'device.pair.resolved',
          'node.pair.requested',
          'node.pair.resolved',
        }.contains(e.event.name),
      )
      .map((_) {});

  Future<DeviceList> devices() async => DeviceList.fromJson(
    await _connection.request('device.pair.list', params: const {}),
  );

  Future<void> approveDevice(String requestId) => _connection.request(
    'device.pair.approve',
    params: {'requestId': requestId},
  );

  Future<void> rejectDevice(String requestId) => _connection.request(
    'device.pair.reject',
    params: {'requestId': requestId},
  );

  /// Removes a paired device; its connections end at once.
  Future<void> removeDevice(String deviceId) =>
      _connection.request('device.pair.remove', params: {'deviceId': deviceId});

  Future<List<NodeInfo>> nodes() async {
    final answer = await _connection.request('node.list', params: const {});
    return [
      for (final node in answer.objects('nodes'))
        if (node.text('nodeId') != null) NodeInfo.fromJson(node),
    ];
  }

  /// Approves the commands a node declares; see [NodeInfo.pendingRequestId].
  Future<void> approveNode(String requestId) => _connection.request(
    'node.pair.approve',
    params: {'requestId': requestId},
  );

  Future<void> rejectNode(String requestId) =>
      _connection.request('node.pair.reject', params: {'requestId': requestId});

  /// Runs a command on a node and returns its result. Throws
  /// `GatewayRejected` with the node's error.
  Future<Object?> invoke({
    required String nodeId,
    required String command,
    JsonMap? params,
    Duration timeout = const Duration(seconds: 30),
    String? idempotencyKey,
    CancelToken? cancel,
  }) async {
    final answer = await _connection.request(
      'node.invoke',
      params: {
        'nodeId': nodeId,
        'command': command,
        'params': ?params,
        'timeoutMs': timeout.inMilliseconds,
        'idempotencyKey': idempotencyKey ?? newUuid(),
      },
      // The gateway reports the node's timeout itself; ours is the safety net.
      timeout: timeout + const Duration(seconds: 5),
      cancel: cancel,
    );
    return answer['payload'];
  }

  /// Creates a setup code for another device. [publicUrl] is the address at
  /// which it will reach the gateway. Needs the scope `operator.admin`.
  Future<CreatedSetupCode> createSetupCode({
    String? publicUrl,
    bool withQr = true,
  }) async => readAnswer(
    'device.pair.setupCode',
    await _connection.request(
      'device.pair.setupCode',
      params: {'publicUrl': ?publicUrl, 'includeQr': withQr},
    ),
    CreatedSetupCode.fromJson,
  );
}
