import 'dart:async';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'link.dart';

/// Commands one node may have open at once. More mean it stopped answering.
const int maxOpenInvokes = 64;

/// The longest deadline that is kept; callers that ask for more get this.
const Duration maxInvokeTimeout = Duration(hours: 1);

/// Why a command failed, in the words of the node or of the reference.
@immutable
final class NodeFailure {
  const NodeFailure(this.code, this.message, {this.details});

  static const NodeFailure timeout = NodeFailure(
    'TIMEOUT',
    'node invoke timed out',
  );

  static const NodeFailure cancelled = NodeFailure(
    'ABORTED',
    'node invoke cancelled',
  );

  static const NodeFailure busy = NodeFailure(
    'BUSY',
    'node has too many commands open',
  );

  final String code;
  final String message;

  /// For example which operating system permission is missing.
  final JsonMap? details;

  /// [code] is empty when the node named none.
  String get text => code.isEmpty ? message : '$code: $message';

  JsonMap toJson() => withoutNulls({
    'code': code.isEmpty ? null : code,
    'message': message,
    'details': details,
  });
}

/// What a node answered to a command.
@immutable
final class NodeReply {
  const NodeReply.ok(this.payloadJson) : failure = null;

  const NodeReply.failed(NodeFailure this.failure) : payloadJson = null;

  /// Null when the command returns nothing.
  final String? payloadJson;
  final NodeFailure? failure;

  bool get isOk => failure == null;
}

final class _Open {
  _Open(this.connId);

  final String connId;
  final Completer<NodeReply> completer = Completer();
  String command = '';
  Timer? deadline;
}

/// Sends commands to nodes and matches the answers to them.
///
/// A timer exists only while a command with a deadline is open.
final class InvokeBroker {
  InvokeBroker(this._random);

  final Random _random;
  final Map<String, _Open> _open = {};

  int get openCount => _open.length;

  String _newId() {
    String hex(int digits) =>
        [for (var i = 0; i < digits; i++) _random.nextInt(16).toRadixString(16)]
            .join();
    return '${hex(8)}-${hex(4)}-4${hex(3)}-a${hex(3)}-${hex(12)}';
  }

  /// Asks the node to run [command]. A [timeout] of zero waits as long as the
  /// node stays connected. Never completes with an error.
  Future<NodeReply> send(
    NodeLink link, {
    required String nodeId,
    required String command,
    required String? paramsJson,
    required Duration timeout,
    required String idempotencyKey,
    CancelToken? cancel,
  }) {
    if (cancel?.isCancelled ?? false) {
      return Future.value(const NodeReply.failed(NodeFailure.cancelled));
    }
    if (_open.values.where((o) => o.connId == link.connId).length >=
        maxOpenInvokes) {
      return Future.value(const NodeReply.failed(NodeFailure.busy));
    }
    final id = _newId();
    final open = _Open(link.connId)..command = command;
    _open[id] = open;
    final deadline = timeout > maxInvokeTimeout ? maxInvokeTimeout : timeout;
    if (deadline > Duration.zero) {
      open.deadline = Timer(
        deadline,
        () => _settle(id, const NodeReply.failed(NodeFailure.timeout)),
      );
    }
    if (cancel != null) {
      unawaited(
        cancel.whenCancelled.then(
          (_) => _settle(id, const NodeReply.failed(NodeFailure.cancelled)),
        ),
      );
    }
    link.send('node.invoke.request', {
      'id': id,
      'nodeId': nodeId,
      'command': command,
      'paramsJSON': paramsJson,
      'timeoutMs': deadline.inMilliseconds,
      'idempotencyKey': idempotencyKey,
    });
    return open.completer.future;
  }

  /// The answer of a node. False when nothing waits for it, because it came too
  /// late or from another connection.
  bool complete(String connId, String invokeId, NodeReply reply) {
    if (_open[invokeId]?.connId != connId) return false;
    _settle(invokeId, reply);
    return true;
  }

  /// Fails what was sent over a connection that is gone.
  void dropConnection(String connId) {
    final gone = [
      for (final entry in _open.entries)
        if (entry.value.connId == connId) entry.key,
    ];
    for (final id in gone) {
      final command = _open[id]!.command;
      _settle(
        id,
        NodeReply.failed(
          NodeFailure('DISCONNECTED', 'node disconnected ($command)'),
        ),
      );
    }
  }

  void close() {
    for (final id in [..._open.keys]) {
      _settle(id, const NodeReply.failed(NodeFailure.cancelled));
    }
  }

  void _settle(String id, NodeReply reply) {
    final open = _open.remove(id);
    if (open == null) return;
    open.deadline?.cancel();
    open.completer.complete(reply);
  }
}
